{{/*
The config of the node collector.
*/}}
{{- define "opentelemetry-collectors.node.config" -}}
{{- $v := .Values.collectors.node }}
{{- $detection := include "opentelemetry-collectors.resourceDetection" (dict "root" . "scope" "node") }}
{{- $global := include "opentelemetry-collectors.resourceGlobal" . }}
receivers:
  otelarrow:
    protocols:
      grpc:
        endpoint: "0.0.0.0:4317"
        keepalive:
          server_parameters:
            max_connection_age: 1m
            max_connection_age_grace: 10m
  otlp:
    protocols:
      http:
        endpoint: "0.0.0.0:4318"
        include_metadata: true
        cors:
          allowed_origins:
            - "*"
          allowed_headers:
            - "*"
          max_age: 7200
  {{- if $v.logs.enabled }}
  file_log:
    include:
      - /var/log/pods/*/*/*.log
    exclude: []
    start_at: end
    retry_on_failure:
      enabled: true
    storage: file_storage
    include_file_path: true
    include_file_name: false
    skip_unmodified_files: true
    operators:
      - type: container
        id: container-parser
        max_log_size: 102400
      - type: add
        id: log-source
        field: attributes["log.source"]
        value: EXPR(attributes["log.file.path"] + "/" + attributes["log.iostream"])
      - type: recombine
        id: stack-trace-lines
        combine_field: body
        source_identifier: attributes["log.source"]
        is_first_entry: >-
          body matches "^[^\\s]" and not (body matches
          "^(Caused by: |Traceback \\(most recent call last\\):|During handling of the above exception|The above exception was the direct cause|\\[signal |goroutine \\d+ \\[|created by |[\\w./*()-]+\\(.*\\)$)")
        combine_with: "\n"
        max_log_size: 102400
        force_flush_period: 1s
      - type: recombine
        id: python-exception-line
        combine_field: body
        source_identifier: attributes["log.source"]
        is_last_entry: 'not (body matches "Traceback \\(most recent call last\\):\\n")'
        combine_with: "\n"
        max_log_size: 102400
        force_flush_period: 2s
      - type: recombine
        id: jul-header-line
        combine_field: body
        source_identifier: attributes["log.source"]
        is_last_entry: 'not (body matches "^[A-Z][a-z]{2} \\d{1,2}, \\d{4} \\d{1,2}:\\d{2}:\\d{2} [AP]M [^\\n]+$")'
        combine_with: "\n"
        max_log_size: 102400
        force_flush_period: 2s
      - type: recombine
        id: exception-block
        combine_field: body
        source_identifier: attributes["log.source"]
        is_first_entry: 'not (body matches "^(?:[A-Za-z_$][\\w$]*\\.)+[A-Z][\\w$]*(?:Exception|Error|Throwable)(?::[^\\n]*)?\\n\\s+at ")'
        combine_with: "\n"
        max_log_size: 102400
        force_flush_period: 2s
      - type: remove
        id: log-source-remove
        field: attributes["log.source"]
  {{- end }}
  prometheus:
    config:
      global:
        {{- include "opentelemetry-collectors.prometheusGlobal" . | nindent 8 }}
      scrape_configs:
        {{- $jobs := include "opentelemetry-collectors.kubeletJobs" (dict "root" . "prefix" "" "fargate" (.Values.aws.fargate.enabled | ternary "drop" "") "ownNode" (not $v.targetAllocator.enabled) "kubelet" $v.kubelet.enabled "cadvisor" $v.cadvisor.enabled) }}
        {{- if $jobs }}
        {{- $jobs | nindent 8 }}
        {{- else }} []
        {{- end }}

exporters:
  # Local troubleshooting only. Do not add it to a pipeline.
  debug:
    verbosity: detailed
    sampling_initial: 5
    sampling_thereafter: 200
  otlp_http:
    {{- include "opentelemetry-collectors.exporterConfig" . | nindent 4 }}
    sending_queue:
      storage: file_storage

extensions:
  file_storage:
    directory: /var/lib/otelcol
    max_size: {{ $v.fileStorage.maxSize }}
  {{- include "opentelemetry-collectors.basicAuthExtension" . | nindent 2 }}

processors:
  batch:
    send_batch_size: 8192
    timeout: 2s
  k8s_attributes:
    wait_for_metadata: true
    wait_for_metadata_timeout: 10s
    {{- include "opentelemetry-collectors.k8sAttributes" (dict "daemonset" true "profiles" false) | nindent 4 }}
  {{- if $v.logs.enabled }}
  # A separate instance, so that the exclusion keys are not added to the other signals.
  k8s_attributes/logs:
    wait_for_metadata: true
    wait_for_metadata_timeout: 10s
    {{- include "opentelemetry-collectors.k8sAttributes" (dict "daemonset" true "profiles" false "logsExclusion" true) | nindent 4 }}
  # Only a record of file_log has log.file.path.
  filter/excluded_container_logs:
    error_mode: ignore
    log_conditions:
      - >-
        log.attributes["log.file.path"] != nil and
        resource.attributes[Concat(["io.opentelemetry.discovery.logs.", resource.attributes["k8s.container.name"], "/enabled"], "")] == "false"
      - >-
        log.attributes["log.file.path"] != nil and
        resource.attributes["io.opentelemetry.discovery.logs/enabled"] == "false" and
        resource.attributes[Concat(["io.opentelemetry.discovery.logs.", resource.attributes["k8s.container.name"], "/enabled"], "")] == nil
  {{- end }}
  transform/service_name_aside:
    {{- include "opentelemetry-collectors.serviceNameAside" . | nindent 4 }}
  transform/service_name_restore:
    {{- include "opentelemetry-collectors.serviceNameRestore" . | nindent 4 }}
  transform/scrape_job_aside:
    {{- include "opentelemetry-collectors.scrapeJobAside" . | nindent 4 }}
  transform/scrape_job_fallback:
    {{- include "opentelemetry-collectors.scrapeJobFallback" . | nindent 4 }}
  resource/node:
    {{- include "opentelemetry-collectors.resourceNode" . | nindent 4 }}
  {{- with $detection }}
  resource_detection/env:
    {{- . | nindent 4 }}
  {{- end }}
  {{- with $global }}
  resource/global:
    {{- . | nindent 4 }}
  {{- end }}
  transform/delete_attributes:
    error_mode: ignore
    log_statements:
      {{- if $v.logs.enabled }}
      - context: resource
        statements:
          - delete_matching_keys(resource.attributes, "^io\\.opentelemetry\\.discovery\\.logs[./]")
      {{- end }}
      - context: log
        statements:
          - delete_key(log.attributes, "logtag") where log.attributes["log.file.path"] != nil
          - delete_key(log.attributes, "log.file.path")
  filter/drop_noisy_trace_urls:
    error_mode: ignore
    traces:
      span:
        - IsMatch(span.name, "graphql.resolve .+\\.\\d.+")
        - |
          (span.attributes["http.method"] == "GET" or span.attributes["http.request.method"] == "GET") and (
            false
            {{ range $pattern := $v.traces.noisyUrlPatterns }}
            {{ range $attr := $v.traces.noisyUrlAttributes }}
            or IsMatch(span.attributes["{{ $attr }}"], "{{ $pattern | replace "\\" "\\\\" | replace "\"" "\\\"" }}")
            {{ end }}
            {{ end }}
          )
        - resource.attributes["k8s.namespace.name"] != nil and span.kind == SPAN_KIND_SERVER and span.attributes["db.system.name"] != nil and IsMatch(span.attributes["network.peer.address"], "^(127\\.|::1$)")
        - span.kind == SPAN_KIND_CLIENT and IsMatch(span.attributes["server.address"], "^alloy-profile-receiver\\.")
  transform/log_severity:
    {{- include "opentelemetry-collectors.logSeverity" . | nindent 4 }}
  transform/mask_secrets:
    {{- include "opentelemetry-collectors.secretMask" . | nindent 4 }}

  transform:
    {{- include "opentelemetry-collectors.transform" (dict "root" . "signals" (list "traces" "metrics" "logs" "profiles")) | nindent 4 }}

service:
  extensions:
    - file_storage
    {{- if .Values.exporter.basicAuth.username }}
    - basicauth
    {{- end }}
  telemetry:
    {{- include "opentelemetry-collectors.serviceTelemetry" (dict "root" . "endpoint" (ternary "localhost:4317" "" (ne .Values.selfTelemetry.endpoint ""))) | nindent 4 }}
  pipelines:
    logs:
      receivers:
        - otlp
        - otelarrow
        {{- if $v.logs.enabled }}
        - file_log
        {{- end }}
      processors:
        - transform/service_name_aside
        {{- if $v.logs.enabled }}
        - k8s_attributes/logs
        - filter/excluded_container_logs
        {{- else }}
        - k8s_attributes
        {{- end }}
        - transform/service_name_restore
        - resource/node
        {{- if $detection }}
        - resource_detection/env
        {{- end }}
        {{- if $global }}
        - resource/global
        {{- end }}
        - transform/delete_attributes
        - transform/log_severity
        - transform/mask_secrets
        - batch
        - transform
      exporters:
        - otlp_http
    metrics:
      receivers:
        - otlp
        - otelarrow
      processors:
        - transform/service_name_aside
        - k8s_attributes
        - transform/service_name_restore
        - resource/node
        {{- if $detection }}
        - resource_detection/env
        {{- end }}
        {{- if $global }}
        - resource/global
        {{- end }}
        - batch
        - transform
      exporters:
        - otlp_http
    # An SDK can set k8s.pod.uid next to its own service.name. We thus run the scrape job
    # transforms only in the pipeline of the prometheus receiver.
    metrics/scrape:
      receivers:
        - prometheus
      processors:
        - transform/scrape_job_aside
        - k8s_attributes
        - transform/scrape_job_fallback
        - resource/node
        {{- if $detection }}
        - resource_detection/env
        {{- end }}
        {{- if $global }}
        - resource/global
        {{- end }}
        - batch
        - transform
      exporters:
        - otlp_http
    # The otelarrow receiver and the batch processor do not have a profiles signal.
    profiles:
      receivers:
        - otlp
      processors:
        - transform/service_name_aside
        - k8s_attributes
        - transform/service_name_restore
        - resource/node
        {{- if $detection }}
        - resource_detection/env
        {{- end }}
        {{- if $global }}
        - resource/global
        {{- end }}
        - transform
      exporters:
        - otlp_http
    traces:
      receivers:
        - otlp
        - otelarrow
      processors:
        - filter/drop_noisy_trace_urls
        - transform/service_name_aside
        - k8s_attributes
        - transform/service_name_restore
        - resource/node
        {{- if $detection }}
        - resource_detection/env
        {{- end }}
        {{- if $global }}
        - resource/global
        {{- end }}
        - batch
        - transform
      exporters:
        - otlp_http
{{- end }}
