{{- define "opentelemetry-gateway.baseConfig" -}}
receivers:
  otelarrow:
    protocols:
      grpc:
        endpoint: "0.0.0.0:4317"
        include_metadata: true
        keepalive:
          server_parameters:
            max_connection_age: 1m
            max_connection_age_grace: 10m
  otlp:
    protocols:
      # The otelarrow receiver does not accept profiles, so OTLP gRPC uses a second port.
      grpc:
        endpoint: "0.0.0.0:4319"
        include_metadata: true
        keepalive:
          server_parameters:
            max_connection_age: 1m
            max_connection_age_grace: 10m
      http:
        endpoint: "0.0.0.0:4318"
        include_metadata: true
        cors:
          allowed_origins:
            - "http://*"
            - "https://*"
          allowed_headers:
            - "*"
          max_age: 7200
  loki:
    protocols:
      http:
        endpoint: "0.0.0.0:3500"
        include_metadata: true
    use_incoming_timestamp: true

exporters:
  # Local troubleshooting only. Do not add it to a pipeline.
  debug:
    verbosity: detailed
    sampling_initial: 5
    sampling_thereafter: 200
  otlp_http/tempo:
    endpoint: {{ .Values.endpoints.traces | quote }}
    headers:
      x-scope-orgid: {{ .Values.defaultTenant | quote }}
    tls:
      insecure: true
  otlp_http/mimir:
    endpoint: {{ .Values.endpoints.metrics | quote }}
    auth:
      authenticator: headers_setter
    tls:
      insecure: true
    retry_on_failure:
      max_elapsed_time: 20s
      max_interval: 5s
  otlp_http/loki:
    endpoint: {{ .Values.endpoints.logs | quote }}
    auth:
      authenticator: headers_setter
    tls:
      insecure: true
    retry_on_failure:
      max_elapsed_time: 20s
      max_interval: 5s
  otlp_http/pyroscope:
    endpoint: {{ .Values.endpoints.profiles | quote }}
    auth:
      authenticator: headers_setter
    tls:
      insecure: true
    retry_on_failure:
      max_elapsed_time: 20s
      max_interval: 5s
    sending_queue:
      batch:
        flush_timeout: 2s
        min_size: 8192

extensions:
  health_check:
    endpoint: "0.0.0.0:13133"

  # https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/main/extension/headerssetterextension/README.md
  headers_setter:
    headers:
      # The tenant from the request, when present.
      - action: insert
        key: x-scope-orgid
        from_context: x-scope-orgid
      # The default tenant otherwise.
      - action: insert
        key: x-scope-orgid
        value: {{ .Values.defaultTenant | quote }}

{{- $resourceKeys := list
  "cloud.account.id"
  "cloud.provider"
  "cloud.region"
  "k8s.cluster.name"
  "k8s.container.name"
  "k8s.cronjob.name"
  "k8s.daemonset.name"
  "k8s.deployment.name"
  "k8s.namespace.name"
  "k8s.statefulset.name"
}}
{{- $resourceDimensions := list
  "deployment.environment.name"
  "service.namespace"
  "service.version"
  "telemetry.sdk.language"
}}
{{- $spanMetricsKeys := uniq (concat (sortAlpha (concat (list "service.name" "telemetry.sdk.name") $resourceKeys $resourceDimensions)) .Values.spanMetrics.extraDimensions) }}
{{- $serviceAttributes := list
  "cloud.platform"
  "os.name"
  "telemetry.distro.name"
  "telemetry.distro.version"
  "telemetry.sdk.version"
  "vcs.ref.head.name"
  "vcs.ref.head.revision"
  "vcs.repository.url.full"
}}
connectors:
  {{- if .Values.spanMetrics.enabled }}
  {{- $spanDimensions := list
    "db.system.name"
    "error.type"
    "http.request.method"
    "http.response.status_code"
    "http.route"
    "messaging.system.name"
    "rpc.status_code"
    "rpc.system.name"
    "server.address"
    "server.service.name"
  }}
  {{- range .Values.spanMetrics.extraDimensions }}
  {{- if has . (list "service.name" "span.name" "span.kind" "status.code" "collector.instance.id") }}
  {{- fail (printf "spanMetrics.extraDimensions must not contain the intrinsic dimension %q" .) }}
  {{- end }}
  {{- end }}
  # https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/main/connector/spanmetricsconnector/README.md
  span_metrics:
    histogram:
      unit: s
      exponential:
        max_size: 160
    aggregation_temporality: AGGREGATION_TEMPORALITY_CUMULATIVE
    metrics_flush_interval: 15s
    metrics_expiration: 5m
    resource_metrics_cache_size: 20000
    aggregation_cardinality_limit: 5000
    events:
      enabled: true
      dimensions:
        - name: exception.type
    exemplars:
      enabled: true
      max_per_data_point: 1
    add_resource_attributes: true
    dimensions:
      {{- range uniq (concat (sortAlpha (concat $resourceDimensions $spanDimensions)) .Values.spanMetrics.extraDimensions) }}
      - name: {{ . | quote }}
      {{- end }}
    resource_metrics_key_attributes:
      {{- range $spanMetricsKeys }}
      - {{ . | quote }}
      {{- end }}
  {{- end }}
  {{- if .Values.grafanaCloudMetrics.enabled }}
  # https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/main/connector/grafanacloudconnector/README.md
  grafana_cloud:
    host_identifiers:
      - k8s.node.name
      - k8s.node.uid
      - host.name
      - host.id
    metrics_flush_interval: 60s
  {{- end }}

processors:
  batch:
    send_batch_size: 8192
    timeout: 2s
    metadata_keys:
      - x-scope-orgid
  groupbyattrs/loki:
    keys: {{ toJson .Values.indexedLabels }}

  # https://github.com/open-telemetry/opentelemetry-collector/blob/main/processor/memorylimiterprocessor/README.md
  memory_limiter:
    check_interval: 1s
    limit_percentage: 80
    spike_limit_percentage: 25

  # Source:
  # https://nais.io/blog/posts/otel-from-0-to-100/
  filter/drop_noisy_trace_urls:
    error_mode: ignore
    traces:
      span:
        - IsMatch(span.name, "graphql.resolve .+\\.\\d.+")
        - |
          (span.attributes["http.method"] == "GET" or span.attributes["http.request.method"] == "GET") and (
            false
            {{ range $pattern := .Values.noisyUrlPatterns }}
            {{ range $attr := $.Values.noisyUrlAttributes }}
            or IsMatch(span.attributes["{{ $attr }}"], "{{ $pattern | replace "\\" "\\\\" | replace "\"" "\\\"" }}")
            {{ end }}
            {{ end }}
          )
        - resource.attributes["k8s.namespace.name"] != nil and span.kind == SPAN_KIND_SERVER and span.attributes["db.system.name"] != nil and IsMatch(span.attributes["network.peer.address"], "^(127\\.|::1$)")
        - span.kind == SPAN_KIND_CLIENT and IsMatch(span.attributes["server.address"], "^alloy-profile-receiver\\.")
  transform:
    error_mode: ignore
    trace_statements:
      - context: resource
        statements:
          {{- include "opentelemetry-gateway.resourceStatements" (dict "root" . "signal" "traces") | trim | nindent 10 }}
      - context: span
        statements:
          {{- include "opentelemetry-gateway.spanStatements" . | nindent 10 }}
    metric_statements:
      - context: resource
        statements:
          {{- include "opentelemetry-gateway.resourceStatements" (dict "root" . "signal" "metrics") | trim | nindent 10 }}
          # The kubernetes-mixin dashboards, rules, and alerts need the cluster label.
          - set(resource.attributes["cluster"], resource.attributes["k8s.cluster.name"]) where (resource.attributes["cluster"] == nil and resource.attributes["k8s.cluster.name"] != nil)
          - limit(resource.attributes, 75, {{ toJson (concat $resourceKeys $resourceDimensions $serviceAttributes (list "cluster" "k8s.pod.name" "process.runtime.name" "service.instance.id" "service.name")) }})
          - truncate_all(resource.attributes, 2048)
      - context: datapoint
        statements:
          # Copies to datapoint attributes, so a query can select on them.
          # https://grafana.com/docs/opentelemetry/collector/opentelemetry-collector/
          - set(attributes["deployment.environment.name"], resource.attributes["deployment.environment.name"]) where resource.attributes["deployment.environment.name"] != nil
          - set(attributes["service.version"], resource.attributes["service.version"]) where resource.attributes["service.version"] != nil
          - limit(datapoint.attributes, 50, [])
          - truncate_all(datapoint.attributes, 2048)
    log_statements:
      - context: resource
        statements:
          {{- include "opentelemetry-gateway.resourceStatements" (dict "root" . "signal" "logs") | trim | nindent 10 }}
          - truncate_all(resource.attributes, 2048)
    profile_statements:
      - context: resource
        statements:
          {{- include "opentelemetry-gateway.resourceStatements" (dict "root" . "signal" "profiles") | trim | nindent 10 }}
          # Pyroscope stores every resource attribute of a profile as a label.
          - keep_keys(resource.attributes, {{ toJson (concat .Values.indexedLabels .Values.profileLabels | uniq) }})
  {{- if .Values.spanMetrics.enabled }}

  transform/span_metrics_resource:
    error_mode: ignore
    metric_statements:
      - context: resource
        statements:
          - keep_keys(resource.attributes, {{ toJson (concat $spanMetricsKeys $serviceAttributes) }})
      - context: datapoint
        statements:
          # The connector does not set this attribute on the overflow series. Without it, all pods write the same series.
          - set(datapoint.attributes["collector.instance.id"], "${env:POD_NAME}") where datapoint.attributes["otel.metric.overflow"] == true
  {{- end }}

  transform/log_severity:
    {{- include "opentelemetry-gateway.logSeverity" . | nindent 4 }}
  transform/mask_secrets:
    {{- include "opentelemetry-gateway.secretMask" . | nindent 4 }}

  transform/loki:
    error_mode: ignore
    log_statements:
      - context: resource
        statements:
          # https://opentelemetry.io/docs/specs/semconv/non-normative/k8s-attributes/#how-servicename-should-be-calculated
          {{- range list "service_name" "instance" "app" "k8s.deployment.name" "k8s.replicaset.name" "k8s.statefulset.name" "k8s.daemonset.name" "k8s.cronjob.name" "k8s.job.name" "k8s.container.name" "component" "container" "job" }}
          - set(resource.attributes["service.name"], resource.attributes["{{ . }}"]) where (resource.attributes["service.name"] == nil and resource.attributes["{{ . }}"] != nil)
          {{- end }}

service:
  telemetry:
    logs:
      encoding: json
    resource:
      service.name: ""
      service.version: ""
    {{- with .Values.selfTelemetry.endpoint }}
    traces:
      sampler:
        parent_based:
          root:
            trace_id_ratio_based:
              ratio: {{ $.Values.selfTelemetry.tracesSampleRatio }}
      processors:
        - batch:
            exporter:
              otlp:
                protocol: grpc
                endpoint: http://{{ . }}
    {{- end }}
    metrics:
      level: detailed
      {{- with .Values.selfTelemetry.endpoint }}
      readers:
        - periodic:
            interval: 30000
            exporter:
              otlp:
                protocol: grpc
                endpoint: http://{{ . }}
                default_histogram_aggregation: base2_exponential_bucket_histogram
      {{- end }}
  extensions:
    - health_check
    - headers_setter
  pipelines:
    #--------------------------------------------------------------------
    # OTLP metrics
    #--------------------------------------------------------------------
    metrics:
      receivers:
        - otlp
        - otelarrow
      processors:
        - memory_limiter
        - transform
        - batch
      exporters:
        - otlp_http/mimir

    #--------------------------------------------------------------------
    # OTLP traces
    #--------------------------------------------------------------------
    traces:
      receivers:
        - otlp
        - otelarrow
      processors:
        - memory_limiter
        - filter/drop_noisy_trace_urls
        - transform
        - batch
      exporters:
        - otlp_http/tempo
        {{- if .Values.spanMetrics.enabled }}
        - span_metrics
        {{- end }}
        {{- if .Values.grafanaCloudMetrics.enabled }}
        - grafana_cloud
        {{- end }}
    {{- if .Values.spanMetrics.enabled }}

    #--------------------------------------------------------------------
    # Span-derived metrics (RED: rate, errors, duration)
    #--------------------------------------------------------------------
    metrics/span_metrics:
      receivers:
        - span_metrics
      processors:
        - memory_limiter
        - transform/span_metrics_resource
        - transform
        - batch
      exporters:
        - otlp_http/mimir
    {{- end }}
    {{- if .Values.grafanaCloudMetrics.enabled }}

    #--------------------------------------------------------------------
    # Grafana Cloud host metrics, derived from traces
    #--------------------------------------------------------------------
    metrics/grafanacloud:
      receivers:
        - grafana_cloud
      processors:
        - memory_limiter
        - transform
        - batch
      exporters:
        - otlp_http/mimir
    {{- end }}

    #--------------------------------------------------------------------
    # OTLP logs
    #--------------------------------------------------------------------
    logs/otlp:
      receivers:
        - otlp
        - otelarrow
      processors:
        - memory_limiter
        - transform
        - transform/log_severity
        - transform/mask_secrets
        - batch
        - groupbyattrs/loki
      exporters:
        - otlp_http/loki

    #--------------------------------------------------------------------
    # Loki push logs (promtail format)
    #--------------------------------------------------------------------
    logs/loki:
      receivers:
        - loki
      processors:
        - memory_limiter
        - transform
        - transform/log_severity
        - transform/mask_secrets
        - batch
        - groupbyattrs/loki
        - transform/loki
      exporters:
        - otlp_http/loki

    #--------------------------------------------------------------------
    # OTLP profiles
    #
    # The batch processor does not have a profiles signal. The exporter batches
    # in its queue instead.
    #--------------------------------------------------------------------
    profiles:
      receivers:
        - otlp
      processors:
        - memory_limiter
        - transform
      exporters:
        - otlp_http/pyroscope
{{- end -}}
