{{/*
The config of the node-scraper collector.
*/}}
{{- define "opentelemetry-collectors.nodeScraper.config" -}}
{{- $v := .Values.collectors.nodeScraper }}
{{- $metrics := or $v.kubelet.enabled $v.cadvisor.enabled $v.targetAllocator.enabled }}
{{- $detection := include "opentelemetry-collectors.resourceDetection" (dict "root" . "scope" "node") }}
{{- $global := include "opentelemetry-collectors.resourceGlobal" . }}
{{- $dropKubeStateMetrics := eq (include "opentelemetry-collectors.clusterScrapesKubeStateMetrics" .) "true" }}
receivers:
  {{- if $v.logs.enabled }}
  file_log:
    include:
      - /var/log/pods/*/*/*.log
    exclude: []
    start_at: beginning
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
          "^(Caused by: |Traceback \\(most recent call last\\):|During handling of the above exception|The above exception was the direct cause|\\[signal |goroutine \\d+ \\[|created by |--- End of |\\}$|Stack trace:$|#\\d+ |[\\w./*()-]+\\(.*\\)$)")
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
  {{- if $metrics }}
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
    # The collector of an earlier chart version has the lock on the files until its pod stops.
    timeout: 10m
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
  {{- if $v.logs.enabled }}
  # A separate instance, so that the exclusion keys are not added to the metrics.
  k8s_attributes/logs:
    wait_for_metadata: true
    wait_for_metadata_timeout: 10s
    {{- include "opentelemetry-collectors.k8sAttributes" (dict "daemonset" true "profiles" false "logsExclusion" true) | nindent 4 }}
  filter/excluded_container_logs:
    error_mode: ignore
    log_conditions:
      - resource.attributes[Concat(["io.opentelemetry.discovery.logs.", resource.attributes["k8s.container.name"], "/enabled"], "")] == "false"
      - >-
        resource.attributes["io.opentelemetry.discovery.logs/enabled"] == "false" and
        resource.attributes[Concat(["io.opentelemetry.discovery.logs.", resource.attributes["k8s.container.name"], "/enabled"], "")] == nil
  {{- end }}
  transform/scrape_job_aside:
    {{- include "opentelemetry-collectors.scrapeJobAside" . | nindent 4 }}
  transform/scrape_job_fallback:
    {{- include "opentelemetry-collectors.scrapeJobFallback" . | nindent 4 }}
  {{- if $dropKubeStateMetrics }}
  # Another kube-state-metrics installation reports the same objects, so a query counts them twice.
  filter/other_kube_state_metrics:
    error_mode: ignore
    metric_conditions:
      - IsMatch(metric.name, "^kube_({{ include "opentelemetry-collectors.kubeStateMetricsKinds" . }})(_|$$)")
      - metric.name == "up" and resource.attributes["service.name"] == "kube-state-metrics"
  {{- end }}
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
  {{- if $v.logs.enabled }}
  transform/delete_attributes:
    error_mode: ignore
    log_statements:
      - context: resource
        statements:
          - delete_matching_keys(resource.attributes, "^io\\.opentelemetry\\.discovery\\.logs[./]")
      - context: log
        statements:
          - delete_key(log.attributes, "logtag")
          - delete_key(log.attributes, "log.file.path")
  transform/log_severity:
    {{- include "opentelemetry-collectors.logSeverity" . | nindent 4 }}
  transform/mask_secrets:
    {{- include "opentelemetry-collectors.secretMask" . | nindent 4 }}
  {{- end }}

  transform:
    {{- include "opentelemetry-collectors.transform" (dict "root" . "signals" (ternary (list "metrics" "logs") (list "metrics") $v.logs.enabled)) | nindent 4 }}

service:
  extensions:
    - file_storage
    - health_check
    {{- if .Values.exporter.basicAuth.username }}
    - basicauth
    {{- end }}
  telemetry:
    {{- include "opentelemetry-collectors.serviceTelemetry" (dict "root" . "endpoint" .Values.selfTelemetry.endpoint) | nindent 4 }}
  pipelines:
    {{- if $v.logs.enabled }}
    logs:
      receivers:
        - file_log
      processors:
        - k8s_attributes/logs
        - filter/excluded_container_logs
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
    {{- end }}
    {{- if $metrics }}
    metrics:
      receivers:
        - prometheus
      processors:
        - transform/scrape_job_aside
        - k8s_attributes
        - transform/scrape_job_fallback
        {{- if $dropKubeStateMetrics }}
        - filter/other_kube_state_metrics
        {{- end }}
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
{{- end }}
