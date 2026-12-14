{{- define "opentelemetry-collectors.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "opentelemetry-collectors.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "opentelemetry-collectors.labels" -}}
helm.sh/chart: {{ include "opentelemetry-collectors.chart" . }}
{{ include "opentelemetry-collectors.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "opentelemetry-collectors.selectorLabels" -}}
app.kubernetes.io/name: {{ include "opentelemetry-collectors.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Labels of the OpenTelemetryCollector objects. The operator copies them to the workload
and the pods, so they exclude the chart version: a chart change alone does not restart
the collectors. They exclude app.kubernetes.io/name too: the operator keeps a name
label that the object has, and the network policies select on the operator's value
<name>-collector.
*/}}
{{- define "opentelemetry-collectors.collectorLabels" -}}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "opentelemetry-collectors.collectorName" -}}
{{- printf "%s-%s" (include "opentelemetry-collectors.fullname" .root) .key }}
{{- end }}

{{- define "opentelemetry-collectors.clusterRoleName" -}}
{{- printf "%s-collectors" (include "opentelemetry-collectors.fullname" .) }}
{{- end }}

{{- define "opentelemetry-collectors.image" -}}
{{- printf "%s:%s" .image.repository (.image.tag | default .root.Chart.AppVersion) }}
{{- end }}

{{- define "opentelemetry-collectors.env" -}}
- name: K8S_NODE_NAME
  valueFrom:
    fieldRef:
      fieldPath: spec.nodeName
- name: OTEL_K8S_NODE_NAME
  valueFrom:
    fieldRef:
      fieldPath: spec.nodeName
- name: OTEL_K8S_NODE_IP
  valueFrom:
    fieldRef:
      fieldPath: status.hostIP
- name: OTEL_K8S_NAMESPACE
  valueFrom:
    fieldRef:
      apiVersion: v1
      fieldPath: metadata.namespace
- name: OTEL_K8S_POD_NAME
  valueFrom:
    fieldRef:
      apiVersion: v1
      fieldPath: metadata.name
- name: OTEL_K8S_POD_IP
  valueFrom:
    fieldRef:
      apiVersion: v1
      fieldPath: status.podIP
- name: OTEL_RESOURCE_ATTRIBUTES
  value: "k8s.pod.name=$(OTEL_K8S_POD_NAME),k8s.namespace.name=$(OTEL_K8S_NAMESPACE),k8s.node.name=$(OTEL_K8S_NODE_NAME),host.name=$(OTEL_K8S_NODE_NAME),k8s.node.ip=$(OTEL_K8S_NODE_IP),k8s.pod.ip=$(OTEL_K8S_POD_IP),k8s.cluster.name={{ required "clusterName is required" .Values.clusterName }}"
{{- end }}

{{- define "opentelemetry-collectors.affinity" -}}
{{- if .Values.aws.fargate.enabled }}
affinity:
  nodeAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      nodeSelectorTerms:
        - matchExpressions:
            {{- range $key, $value := .Values.aws.fargate.nodeSelector }}
            - key: {{ $key }}
              operator: NotIn
              values:
                - {{ $value }}
            {{- end }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.podFields" -}}
{{- with .collector.resources }}
resources:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .collector.podSecurityContext }}
podSecurityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .collector.securityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .collector.priorityClassName }}
priorityClassName: {{ . }}
{{- end }}
{{- with .collector.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .collector.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- include "opentelemetry-collectors.affinity" .root }}
env:
  {{- include "opentelemetry-collectors.env" .root | nindent 2 }}
{{- end }}

{{- define "opentelemetry-collectors.targetAllocatorImage" -}}
{{- printf "%s:%s" .Values.targetAllocator.image.repository .Values.targetAllocator.image.tag }}
{{- end }}

{{- define "opentelemetry-collectors.exporterConfig" -}}
endpoint: {{ required "exporter.endpoint is required" .Values.exporter.endpoint | quote }}
{{- with .Values.exporter.tenant }}
headers:
  X-Scope-OrgID: {{ . | quote }}
{{- end }}
{{- if .Values.exporter.insecureSkipVerify }}
tls:
  insecure_skip_verify: true
{{- end }}
{{- if .Values.exporter.basicAuth.username }}
auth:
  authenticator: basicauth
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.basicAuthExtension" -}}
{{- if .Values.exporter.basicAuth.username }}
basicauth:
  client_auth:
    username: {{ .Values.exporter.basicAuth.username | quote }}
    password: {{ .Values.exporter.basicAuth.password | quote }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.serviceTelemetry" -}}
logs:
  encoding: json
resource:
  service.name: ""
  service.version: ""
metrics:
  level: detailed
  {{- with .endpoint }}
  readers:
    - periodic:
        interval: 30000
        exporter:
          otlp:
            protocol: grpc
            endpoint: http://{{ . }}
            default_histogram_aggregation: base2_exponential_bucket_histogram
  {{- end }}
traces:
  sampler:
    parent_based:
      root:
        trace_id_ratio_based:
          ratio: {{ .root.Values.selfTelemetry.tracesSampleRatio }}
  {{- with .endpoint }}
  processors:
    - batch:
        exporter:
          otlp:
            protocol: grpc
            endpoint: http://{{ . }}
  {{- end }}
{{- end }}

{{- define "opentelemetry-collectors.k8sAttributes" -}}
{{- if .daemonset }}
filter:
  node_from_env_var: OTEL_K8S_NODE_NAME
{{- end }}
passthrough: false
pod_association:
  {{- if .profiles }}
  - sources:
      - from: resource_attribute
        name: container.id
  {{- end }}
  - sources:
      - from: resource_attribute
        name: k8s.pod.uid
  - sources:
      - from: resource_attribute
        name: k8s.pod.name
      - from: resource_attribute
        name: k8s.namespace.name
      - from: resource_attribute
        name: k8s.node.name
  - sources:
      - from: resource_attribute
        name: k8s.pod.ip
  - sources:
      - from: resource_attribute
        name: k8s.pod.name
      - from: resource_attribute
        name: k8s.namespace.name
  - sources:
      - from: connection
extract:
  otel_annotations: true
  metadata:
    {{- include "opentelemetry-collectors.k8sMetadata" . | nindent 4 }}
  labels:
    - tag_name: k8s.app.instance
      key: app.kubernetes.io/instance
      from: pod
    - tag_name: k8s.app.component
      key: app.kubernetes.io/component
      from: pod
{{- end }}

{{- define "opentelemetry-collectors.k8sMetadata" -}}
- k8s.namespace.name
- k8s.pod.name
- k8s.pod.uid
- k8s.node.name
- k8s.pod.start_time
- k8s.deployment.name
- k8s.replicaset.name
- k8s.replicaset.uid
- k8s.daemonset.name
- k8s.daemonset.uid
- k8s.job.name
- k8s.job.uid
- k8s.container.name
- k8s.cronjob.name
- k8s.statefulset.name
- k8s.statefulset.uid
- container.image.tags
- container.image.name
- k8s.cluster.uid
- service.namespace
- service.name
- service.version
- service.instance.id
{{- end }}

{{/*
The prometheus receiver sets service.name to the scrape job. k8s_attributes sets service.name only
when it is missing, so we move the job of a scraped pod aside before k8s_attributes. The series of
the pod then have the service.name of its logs and traces. We keep the job of a series with another
instance, for example a series that a job pushed to the Pushgateway.
*/}}
{{- define "opentelemetry-collectors.scrapeJobAside" -}}
error_mode: ignore
metric_statements:
  - context: resource
    conditions:
      - >-
        attributes["k8s.pod.uid"] != nil and
        (attributes["service.instance.id"] == Concat([attributes["server.address"], attributes["server.port"]], ":") or
        attributes["service.instance.id"] == Concat(["[", attributes["server.address"], "]:", attributes["server.port"]], ""))
    statements:
      - set(attributes["prometheus.scrape.job"], attributes["service.name"])
      - delete_key(attributes, "service.name")
{{- end }}

{{- define "opentelemetry-collectors.scrapeJobFallback" -}}
error_mode: ignore
metric_statements:
  - context: resource
    conditions:
      - attributes["prometheus.scrape.job"] != nil
    statements:
      - set(attributes["service.name"], attributes["prometheus.scrape.job"]) where attributes["service.name"] == nil
      - delete_key(attributes, "prometheus.scrape.job")
{{- end }}

{{- define "opentelemetry-collectors.logSeverity" -}}
error_mode: ignore
log_statements:
  - context: log
    statements:
      - set(log.cache["level"], log.severity_text) where log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and log.severity_text != ""
      - merge_maps(log.cache, ExtractPatterns(log.body, "^(?P<level>[IWEF])\\d{4} \\d{2}:\\d{2}:\\d{2}\\.\\d+ +\\d+ [^\\]]+\\] "), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}.*?\\s(?P<level>DEBUG[1-5]|INFO|NOTICE|WARNING|ERROR|LOG|FATAL|PANIC):\\s{2}"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\x1b\\[[\\d;]+m(?P<level>[A-Z]+)\\x1b\\[0m\\["), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^(?P<level>trce|dbug|info|warn|fail|crit):\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\[\\d{2}:\\d{2}:\\d{2} (?P<level>VRB|DBG|INF|WRN|ERR|FTL)\\]\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^(?:[A-Z][a-z]{2} \\d{1,2}, \\d{4} \\d{1,2}:\\d{2}:\\d{2} [AP]M [^\\n]*\\n)?(?P<level>SEVERE|WARNING|INFO|CONFIG|FINE|FINER|FINEST):\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\d{2}-[A-Z][a-z]{2}-\\d{4} \\d{2}:\\d{2}:\\d{2}\\.\\d{3} (?P<level>SEVERE|WARNING|INFO|CONFIG|FINE|FINER|FINEST) \\["), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\d{4}/\\d{2}/\\d{2} \\d{2}:\\d{2}:\\d{2} \\[(?P<level>debug|info|notice|warn|error|crit|alert|emerg)\\]\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\[[^\\]]+\\] \\[[^:\\]]*:(?P<level>emerg|alert|crit|error|warn|notice|info|debug|trace[1-8])\\]\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\[[^\\]]+\\] \\S+?\\.(?P<level>DEBUG|INFO|NOTICE|WARNING|ERROR|CRITICAL|ALERT|EMERGENCY):\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\[\\d{2}-[A-Z][a-z]{2}-\\d{4} \\d{2}:\\d{2}:\\d{2}(?:\\.\\d+)?\\] (?P<level>DEBUG|NOTICE|WARNING|ERROR|ALERT):\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^(?:\\x1b\\[[\\d;]*m)?\\[Nest\\] \\d+ .*? (?:\\x1b\\[[\\d;]*m)?\\s*(?P<level>VERBOSE|DEBUG|LOG|WARN|ERROR|FATAL)(?:\\x1b\\[[\\d;]*m)?\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^(?:\\x1b\\[\\d+m)?\\d{1,2}:\\d{2}[AP]M(?:\\x1b\\[0m)? (?:\\x1b\\[\\d+m)?(?P<level>TRC|DBG|INF|WRN|ERR|FTL|PNC)(?:\\x1b\\[0m)?\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\x1b\\[\\d+m(?P<level>error|warn|info|http|verbose|debug|silly)\\x1b\\[39m:\\s"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\{(?:\"name\":\"[^\"]*\",\"hostname\":\"[^\"]*\",\"pid\":\\d+,)?\"level\":(?P<level>[1-6]0),"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\d{4}-\\d{2}-\\d{2}T\\S+\\s+(?P<level>TRACE|DEBUG|INFO|WARN|ERROR) \\d* ?--- "), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\s*\\{(?:.*?[{,])?\\s*\"(?i:level|severity|lvl|levelname|level_name|_level_name|loglevel|@l)\"\\s*:\\s*\"(?P<level>[A-Za-z]+)\""), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "(?:^|\\s)(?i:level|severity|lvl|loglevel)=\"?(?P<level>[A-Za-z]+)"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - set(log.cache["level"], "information") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body) and IsMatch(log.body, "^\\{\"@t\":")
      - set(log.severity_number, SEVERITY_NUMBER_TRACE) where IsMatch(log.cache["level"], "(?i)^(trace[1-8]?|trac|trc|trce|vrb|verbose|finest|silly|10)$")
      - set(log.severity_number, SEVERITY_NUMBER_DEBUG) where IsMatch(log.cache["level"], "(?i)^(debug[1-5]?|debu|dbg|dbug|finer|20)$")
      - set(log.severity_number, SEVERITY_NUMBER_DEBUG2) where IsMatch(log.cache["level"], "(?i)^fine$")
      - set(log.severity_number, SEVERITY_NUMBER_DEBUG3) where IsMatch(log.cache["level"], "(?i)^config$")
      - set(log.severity_number, SEVERITY_NUMBER_INFO) where IsMatch(log.cache["level"], "(?i)^(i|info|inf|information|informational|log|http|30)$")
      - set(log.severity_number, SEVERITY_NUMBER_INFO2) where IsMatch(log.cache["level"], "(?i)^notice$")
      - set(log.severity_number, SEVERITY_NUMBER_WARN) where IsMatch(log.cache["level"], "(?i)^(w|warn|warning|wrn|40)$")
      - set(log.severity_number, SEVERITY_NUMBER_ERROR) where IsMatch(log.cache["level"], "(?i)^(e|error|erro|err|fail|severe|50)$")
      - set(log.severity_number, SEVERITY_NUMBER_ERROR2) where IsMatch(log.cache["level"], "(?i)^(crit|critical|dpanic)$")
      - set(log.severity_number, SEVERITY_NUMBER_ERROR3) where IsMatch(log.cache["level"], "(?i)^alert$")
      - set(log.severity_number, SEVERITY_NUMBER_FATAL) where IsMatch(log.cache["level"], "(?i)^(f|fatal|fata|ftl|panic|pani|pnc|emerg|emergency|60)$")
{{- end }}

{{/*
We add the node attributes only in the node scope, because a collector in another scope
receives the telemetry of more than one node. We leave out the env detector. It adds the
pod and the namespace of the collector to the telemetry of a source that is not in a pod.
*/}}
{{- define "opentelemetry-collectors.resourceDetectors" -}}
{{- $detectors := list }}
{{- if .root.Values.aws.enabled }}
{{- $detectors = append $detectors "eks" }}
{{- end }}
{{- if .root.Values.azure.enabled }}
{{- $detectors = append $detectors "aks" }}
{{- $detectors = append $detectors "azure" }}
{{- end }}
{{- if eq .scope "node" }}
{{- $detectors = append $detectors "k8s_api" }}
{{- end }}
{{- join " " $detectors }}
{{- end }}

{{- define "opentelemetry-collectors.resourceDetection" -}}
{{- $detectors := include "opentelemetry-collectors.resourceDetectors" . }}
{{- if $detectors }}
detectors:
  {{- range splitList " " $detectors }}
  - {{ . }}
  {{- end }}
timeout: 15s
override: false
fail_on_missing_metadata: true
{{- if .root.Values.aws.enabled }}
eks:
  node_from_env_var: K8S_NODE_NAME
  resource_attributes:
    cloud.account.id:
      enabled: true
    {{- if eq .scope "node" }}
    cloud.availability_zone:
      enabled: true
    {{- end }}
    cloud.region:
      enabled: true
    {{- if eq .scope "node" }}
    host.id:
      enabled: true
    host.image.id:
      enabled: true
    host.type:
      enabled: true
    {{- end }}
    k8s.cluster.name:
      enabled: true
{{- end }}
{{- if .root.Values.azure.enabled }}
azure:
  resource_attributes:
    {{- if eq .scope "node" }}
    cloud.availability_zone:
      enabled: true
    {{- else }}
    azure.vm.name:
      enabled: false
    azure.vm.scaleset.name:
      enabled: false
    azure.vm.size:
      enabled: false
    host.id:
      enabled: false
    host.name:
      enabled: false
    {{- end }}
{{- end }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.resourceNode" -}}
attributes:
  - action: insert
    key: k8s.cluster.name
    value: {{ required "clusterName is required" .Values.clusterName | quote }}
  - action: insert
    key: host.name
    value: ${env:OTEL_K8S_NODE_NAME}
  - action: insert
    key: k8s.node.name
    value: ${env:OTEL_K8S_NODE_NAME}
  - action: insert
    key: k8s.node.ip
    value: ${env:OTEL_K8S_NODE_IP}
{{- end }}

{{- define "opentelemetry-collectors.resourceGlobal" -}}
{{- with .Values.resourceAttributes }}
attributes:
  {{- range $key, $value := . }}
  - action: insert
    key: {{ $key }}
    value: {{ $value | quote }}
  {{- end }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.prometheusGlobal" -}}
scrape_native_histograms: true
always_scrape_classic_histograms: false
scrape_protocols:
  - PrometheusProto
  - PrometheusText0.0.4
  - OpenMetricsText0.0.1
  - OpenMetricsText1.0.0
{{- end }}

{{- define "opentelemetry-collectors.kubeletJobs" -}}
{{- $root := .root }}
{{- $fargate := .fargate }}
{{- $prefix := .prefix }}
{{- $ownNode := .ownNode }}
{{- range $job := list "kubelet" "kubelet-cadvisor" }}
{{- if or (and (eq $job "kubelet") $.kubelet) (and (eq $job "kubelet-cadvisor") $.cadvisor) }}
- job_name: {{ $prefix }}{{ $job }}
  scrape_interval: {{ $root.Values.targetAllocator.scrapeInterval }}
  scheme: https
  metrics_path: {{ eq $job "kubelet" | ternary "/metrics" "/metrics/cadvisor" }}
  bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
  tls_config:
    insecure_skip_verify: true
  kubernetes_sd_configs:
    - role: node
  relabel_configs:
    {{- if $fargate }}
    {{- range $key, $value := $root.Values.aws.fargate.nodeSelector }}
    - source_labels: [__meta_kubernetes_node_label_{{ regexReplaceAll "[^a-zA-Z0-9_]" $key "_" }}]
      action: {{ $fargate }}
      regex: {{ $value }}
    {{- end }}
    {{- end }}
    {{- if $ownNode }}
    - source_labels: [__meta_kubernetes_node_name]
      action: keep
      regex: ${env:OTEL_K8S_NODE_NAME}
    {{- end }}
    - source_labels: [__address__]
      action: replace
      regex: (.+):(.+)
      replacement: ${1}:10250
      target_label: __address__
    - source_labels: [__meta_kubernetes_node_name]
      target_label: node
  honor_labels: true
  honor_timestamps: true
  metric_relabel_configs:
    - target_label: job
      replacement: kubelet
    {{- if eq $job "kubelet" }}
    - source_labels: [__name__, le]
      action: drop
      regex: (csi_operations|storage_operation_duration)_seconds_bucket;(0.25|2.5|15|25|120|600)
    - source_labels: [__name__]
      action: drop
      regex: kubernetes_feature_enabled
    {{- else }}
    - source_labels: [__name__]
      action: drop
      regex: container_cpu_(load_average_10s|system_seconds_total|user_seconds_total)
    - source_labels: [__name__]
      action: drop
      regex: container_fs_(io_current|reads_merged_total|sector_reads_total|sector_writes_total|writes_merged_total)
    - source_labels: [__name__]
      action: drop
      regex: container_memory_(failures_total|mapped_file|swap)
    - source_labels: [__name__]
      action: drop
      regex: container_(blkio_device_usage_total|file_descriptors|tasks_state|threads_max)
    - source_labels: [__name__]
      action: drop
      regex: container_spec.*
    # For a host-network pod, cAdvisor reports each Cilium device and each lxc device of the node.
    # Cilium creates one lxc device on the node for each pod.
    - source_labels: [__name__, interface]
      action: drop
      regex: container_network_.+;(lxc|cilium_).*
    - source_labels: [id, pod]
      action: drop
      regex: .+;
    {{- end }}
{{- end }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.exporterPort" -}}
{{- $url := urlParse .Values.exporter.endpoint -}}
{{- $port := regexFind ":[0-9]+$" (default "" $url.host) | trimPrefix ":" -}}
{{- default (eq $url.scheme "http" | ternary "80" "443") $port -}}
{{- end }}

{{- define "opentelemetry-collectors.mergeConfig" -}}
{{- $base := fromYaml .base -}}
{{- if hasKey $base "Error" -}}
{{-   fail (printf "the %s collector config is not valid YAML: %s" .name $base.Error) -}}
{{- end -}}
{{- $merged := mustMergeOverwrite $base (.overrides | default dict) -}}
{{- toYaml $merged -}}
{{- end -}}
