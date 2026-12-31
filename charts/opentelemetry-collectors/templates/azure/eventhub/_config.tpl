{{- define "opentelemetry-collectors.eventhub.config" -}}
{{- $v := .Values.azure.eventhub }}
{{- $hubs := $v.hubs }}
{{- if not $hubs }}
{{- fail "azure.eventhub.hubs is required" }}
{{- end }}
receivers:
  {{- range $id, $hub := $hubs }}
  kafka/{{ $id }}:
    brokers:
      - {{ required (printf "azure.eventhub.hubs.%s.namespace is required" $id) $hub.namespace }}:9093
    group_id: {{ include "opentelemetry-collectors.collectorName" (dict "root" $ "key" "eventhub") }}
    initial_offset: earliest
    use_leader_epoch: false
    session_timeout: 30s
    # Azure closes a connection that is idle for 4 minutes.
    conn_idle_timeout: 3m
    metadata:
      refresh_interval: 3m
    tls:
      insecure: false
    auth:
      sasl:
        mechanism: OAUTHBEARER
        oauthbearer_token_source: azure_auth/{{ $id }}
    logs:
      topics:
        - {{ required (printf "azure.eventhub.hubs.%s.name is required" $id) $hub.name }}
      encoding: azure_encoding
    # Without on_permanent_error, a partition stops at the first record that the endpoint rejects, for example with
    # HTTP 401.
    message_marking:
      after: true
      on_error: false
      on_permanent_error: true
    error_backoff:
      enabled: true
      initial_interval: 1s
      multiplier: 1.5
      randomization_factor: 0.5
      max_interval: 30s
      max_elapsed_time: 0
    partition_processing:
      independent: true
      max_in_flight:
        records: 64
        bytes: 1048576
        window: cross_fetch
  {{- end }}

exporters:
  otlp_http:
    {{- include "opentelemetry-collectors.exporterConfig" . | nindent 4 }}
    sending_queue:
      wait_for_result: true
      block_on_overflow: true
      sizer: bytes
      queue_size: 67108864
      batch:
        sizer: bytes
        min_size: 524288
        flush_timeout: 1s

extensions:
  health_check:
    endpoint: 0.0.0.0:13133
  azure_encoding: {}
  {{- range $id, $hub := $hubs }}
  azure_auth/{{ $id }}:
    workload_identity:
      client_id: ${env:AZURE_CLIENT_ID}
      tenant_id: ${env:AZURE_TENANT_ID}
      federated_token_file: ${env:AZURE_FEDERATED_TOKEN_FILE}
    scopes:
      - https://{{ $hub.namespace }}/.default
  {{- end }}
  {{- include "opentelemetry-collectors.basicAuthExtension" . | nindent 2 }}

processors:
  memory_limiter:
    check_interval: 1s
    limit_percentage: 80
    spike_limit_percentage: 25
  # A diagnostic setting can also send metrics to an event hub.
  filter/metrics:
    error_mode: ignore
    log_conditions:
      - log.attributes["azure.category"] == nil and IsString(log.body) and IsMatch(log.body, "\"metricName\"\\s*:") and not IsMatch(log.body, "\"category\"\\s*:")
  # A record that the decoder cannot parse arrives as text.
  transform/unparsed:
    error_mode: ignore
    log_statements:
      - context: log
        conditions:
          - log.attributes["azure.category"] == nil and IsString(log.body)
        statements:
          - merge_maps(log.cache, ExtractPatterns(log.body, "\"category\"\\s*:\\s*\"(?P<category>[^\"]+)\""), "upsert")
          - merge_maps(log.cache, ExtractPatterns(log.body, "\"resourceId\"\\s*:\\s*\"(?P<id>[^\"]+)\""), "upsert")
          - set(log.attributes["azure.category"], log.cache["category"]) where log.cache["category"] != nil
          - set(log.attributes["cloud.resource_id"], log.cache["id"]) where log.cache["category"] != nil and log.cache["id"] != nil
  groupbyattrs:
    keys:
      - azure.category
      - cloud.resource_id
  transform/azure_resource:
    error_mode: ignore
    log_statements:
      - context: resource
        conditions:
          - resource.attributes["cloud.resource_id"] != nil
        statements:
          - set(resource.attributes["azure.resource.id"], ToLowerCase(resource.attributes["cloud.resource_id"]))
          - delete_key(resource.attributes, "cloud.resource_id")
          - >-
            merge_maps(
              resource.cache,
              ExtractPatterns(
                resource.attributes["azure.resource.id"],
                "^/subscriptions/(?P<subscription>[^/]+)(?:/resourcegroups/(?P<group>[^/]+))?(?:/providers/(?P<type>[^/]+/[^/]+)/(?P<name>[^/]+))?"
              ),
              "upsert"
            )
          - set(resource.attributes["cloud.account.id"], resource.cache["subscription"]) where resource.cache["subscription"] != nil
          - set(resource.attributes["azure.resourcegroup.name"], resource.cache["group"]) where resource.cache["group"] != nil and resource.cache["group"] != ""
          - set(resource.attributes["azure.resource.type"], resource.cache["type"]) where resource.cache["type"] != nil and resource.cache["type"] != ""
          - set(resource.attributes["azure.resource.name"], resource.cache["name"]) where resource.cache["name"] != nil and resource.cache["name"] != ""
      - context: resource
        conditions:
          - resource.attributes["azure.category"] != nil
        statements:
          - set(resource.attributes["service.name"], resource.attributes["azure.category"])
          - set(resource.attributes["service.name"], resource.attributes["azure.resource.name"]) where resource.attributes["azure.resource.name"] != nil
          - set(resource.attributes["service.namespace"], resource.attributes["azure.resource.type"]) where resource.attributes["azure.resource.type"] != nil
      # All control plane components of an AKS cluster have the same resource ID, so the category is the service.
      - context: resource
        conditions:
          - resource.attributes["azure.resource.type"] == "microsoft.containerservice/managedclusters" and resource.attributes["azure.category"] != nil
        statements:
          - set(resource.attributes["k8s.cluster.name"], resource.attributes["azure.resource.name"])
          - set(resource.attributes["service.name"], resource.attributes["azure.category"])
          - set(resource.attributes["service.name"], "kube-apiserver-audit") where IsMatch(resource.attributes["azure.category"], "^kube-audit(-admin)?$")
  transform/azure_record:
    error_mode: ignore
    log_statements:
      - context: log
        conditions:
          - resource.attributes["azure.category"] == "PostgreSQLLogs" and log.attributes["errorLevel"] != nil
        statements:
          - set(log.severity_number, SEVERITY_NUMBER_DEBUG) where IsMatch(log.attributes["errorLevel"], "^DEBUG[1-5]$")
          - set(log.severity_number, SEVERITY_NUMBER_INFO) where IsMatch(log.attributes["errorLevel"], "^(INFO|LOG)$")
          - set(log.severity_number, SEVERITY_NUMBER_INFO2) where log.attributes["errorLevel"] == "NOTICE"
          - set(log.severity_number, SEVERITY_NUMBER_WARN) where log.attributes["errorLevel"] == "WARNING"
          - set(log.severity_number, SEVERITY_NUMBER_ERROR) where log.attributes["errorLevel"] == "ERROR"
          - set(log.severity_number, SEVERITY_NUMBER_FATAL) where IsMatch(log.attributes["errorLevel"], "^(FATAL|PANIC)$")
          # 2026-01-31 12:00:00 UTC-697df0a0.1a2b-LOG:  checkpoint complete -> checkpoint complete
          - replace_pattern(log.body, "^\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2} [A-Z]+-[0-9a-f]+\\.[0-9a-f]+-(?:DEBUG[1-5]|INFO|NOTICE|WARNING|ERROR|LOG|FATAL|PANIC):\\s+", "") where IsString(log.body)
      # The client chooses the host name of a request, so we do not send it as host.name, which a backend can index.
      - context: log
        conditions:
          - IsMatch(resource.attributes["azure.category"], "^ApplicationGateway") and log.attributes["host.name"] != nil
        statements:
          - set(log.attributes["http.request.header.host"], log.attributes["host.name"]) where log.attributes["http.request.header.host"] == nil
          - delete_key(log.attributes, "host.name")
      - context: log
        conditions:
          - log.body == nil or log.body == ""
        statements:
          - set(log.body, log.attributes["azure.result.description"]) where log.attributes["azure.result.description"] != nil and IsMatch(resource.attributes["azure.category"], "^AppService")
          - delete_key(log.attributes, "azure.result.description") where log.body == log.attributes["azure.result.description"]
          - set(log.body, log.attributes["log"]) where log.attributes["log"] != nil
          - delete_key(log.attributes, "log") where log.body == log.attributes["log"]
      - context: log
        statements:
          - delete_key(log.attributes, "azure.resource.type") where resource.attributes["azure.resource.type"] != nil
          # Without this, the receiver retries a record above the max_size of the exporter batch without end.
          - set(log.body, Substring(log.body, 0, 262144, utf8_safe=true)) where IsString(log.body) and Len(log.body) > 262144
          - set(log.severity_number, SEVERITY_NUMBER_WARN) where log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsMatch(resource.attributes["azure.category"], "FirewallLog$") and IsMatch(log.attributes["security_rule.action"], "^Block(ed)?$")
          # We read a level only from the text of an AKS control plane log. The level of an audit event is not a severity.
          - set(log.severity_number, SEVERITY_NUMBER_INFO) where log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and log.severity_text == "" and (resource.attributes["azure.resource.type"] != "microsoft.containerservice/managedclusters" or resource.attributes["service.name"] == "kube-apiserver-audit")
      # We write a body for a record without one, for example "GET https://example.com/ 200" or "SecretGet Success".
      - context: log
        conditions:
          - log.body == nil or log.body == ""
        statements:
          - set(log.body, resource.attributes["azure.category"])
          - set(log.body, log.attributes["azure.operation.name"]) where log.attributes["azure.operation.name"] != nil
          - set(log.body, log.attributes["http.request.method"]) where log.attributes["http.request.method"] != nil
          - set(log.cache["url"], log.attributes["url.original"]) where log.attributes["url.original"] != nil
          - set(log.cache["url"], log.attributes["url.full"]) where log.attributes["url.full"] != nil
          - set(log.body, Concat([log.body, log.cache["url"]], " ")) where log.cache["url"] != nil
          - set(log.cache["result"], log.attributes["azure.result.type"]) where log.attributes["azure.result.type"] != nil
          - set(log.cache["result"], log.attributes["security_rule.action"]) where log.attributes["security_rule.action"] != nil
          - set(log.cache["result"], log.attributes["http.response.status_code"]) where log.attributes["http.response.status_code"] != nil
          - set(log.body, Concat([log.body, log.cache["result"]], " ")) where log.cache["result"] != nil
  transform/log_severity:
    {{- include "opentelemetry-collectors.logSeverity" . | nindent 4 }}
  transform/default_severity:
    error_mode: ignore
    log_statements:
      - set(log.severity_number, SEVERITY_NUMBER_INFO) where log.severity_number == SEVERITY_NUMBER_UNSPECIFIED
  transform/mask_secrets:
    {{- include "opentelemetry-collectors.secretMask" . | nindent 4 }}
    {{- list "url.full" "url.path" "url.query" "url.original" "http.request.header.referer" | include "opentelemetry-collectors.secretMaskAttributes" | nindent 4 }}
  transform:
    {{- include "opentelemetry-collectors.transform" (dict "root" . "signals" (list "logs")) | nindent 4 }}

service:
  extensions:
    - health_check
    - azure_encoding
    {{- range $id, $hub := $hubs }}
    - azure_auth/{{ $id }}
    {{- end }}
    {{- if .Values.exporter.basicAuth.username }}
    - basicauth
    {{- end }}
  telemetry:
    {{- include "opentelemetry-collectors.serviceTelemetry" (dict "root" . "endpoint" .Values.selfTelemetry.endpoint) | nindent 4 }}
  pipelines:
    logs:
      receivers:
        {{- range $id, $hub := $hubs }}
        - kafka/{{ $id }}
        {{- end }}
      processors:
        - memory_limiter
        - filter/metrics
        - transform/unparsed
        - groupbyattrs
        - transform/azure_resource
        - transform/azure_record
        - transform/log_severity
        - transform/default_severity
        - transform/mask_secrets
        - transform
      exporters:
        - otlp_http
{{- end }}
