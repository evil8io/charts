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
  health_check: {}
  {{- include "opentelemetry-collectors.basicAuthExtension" . | nindent 2 }}

processors:
  batch:
    send_batch_size: 8192
    timeout: 2s
  k8s_attributes:
    wait_for_metadata: true
    wait_for_metadata_timeout: 10s
    {{- include "opentelemetry-collectors.k8sAttributes" (dict "daemonset" true "profiles" false) | nindent 4 }}
  transform/service_name_aside:
    {{- include "opentelemetry-collectors.serviceNameAside" . | nindent 4 }}
  transform/service_name_restore:
    {{- include "opentelemetry-collectors.serviceNameRestore" . | nindent 4 }}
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
      - context: log
        statements:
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
    - health_check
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
