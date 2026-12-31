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
{{- printf "%s-%s" (include "opentelemetry-collectors.fullname" .root) (.key | kebabcase) }}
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
    {{- if .logsExclusion }}
    {{- include "opentelemetry-collectors.logsExclusionRules" . | nindent 4 }}
  annotations:
    {{- include "opentelemetry-collectors.logsExclusionRules" . | nindent 4 }}
    {{- end }}
{{- end }}

{{/*
The keys of the OpenTelemetry discovery hints that exclude container logs. k8s_attributes reads the pod
before the namespace and keeps the first value.
*/}}
{{- define "opentelemetry-collectors.logsExclusionRules" -}}
- tag_name: io.opentelemetry.discovery.logs/enabled
  key: io.opentelemetry.discovery.logs/enabled
  from: pod
- tag_name: io.opentelemetry.discovery.logs/enabled
  key: io.opentelemetry.discovery.logs/enabled
  from: namespace
- tag_name: io.opentelemetry.discovery.logs.$$1/enabled
  key_regex: io\.opentelemetry\.discovery\.logs\.([^/]+)/enabled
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
Is "true" when the cluster collector scrapes our kube-state-metrics installation. Otherwise, the node-scraper
collector can scrape it, so it must not drop the metrics.
*/}}
{{- define "opentelemetry-collectors.clusterScrapesKubeStateMetrics" -}}
{{- $cluster := .Values.collectors.cluster -}}
{{- $scraped := and .Values.kubeStateMetrics.enabled $cluster.enabled $cluster.targetAllocator.enabled -}}
{{- $labels := (index .Values "kube-state-metrics").prometheus.monitor.additionalLabels | default dict -}}
{{- range $key, $value := $cluster.targetAllocator.matchLabels -}}
{{- if ne (get $labels $key) $value -}}
{{- $scraped = false -}}
{{- end -}}
{{- end -}}
{{- $scraped -}}
{{- end }}

{{/*
The object kinds in the metric names of our kube-state-metrics installation, as a regex. For example, the
entry networkpolicies of kube-state-metrics.collectors is the kind networkpolicy of kube_networkpolicy_labels.
*/}}
{{- define "opentelemetry-collectors.kubeStateMetricsKinds" -}}
{{- $values := index .Values "kube-state-metrics" }}
{{- $collectors := list }}
{{- range $values.collectors }}
{{- if not (has . ($values.collectorsExclude | default list)) }}
{{- $collectors = append $collectors . }}
{{- end }}
{{- end }}
{{- $kinds := list }}
{{- range concat $collectors ($values.collectorsExtra | default list) | uniq }}
{{- if hasSuffix "sses" . }}
{{- $kinds = append $kinds (trimSuffix "es" .) }}
{{- else if hasSuffix "ies" . }}
{{- $kinds = append $kinds (printf "%sy" (trimSuffix "ies" .)) }}
{{- else }}
{{- $kinds = append $kinds (trimSuffix "s" .) }}
{{- end }}
{{- end }}
{{- join "|" $kinds }}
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

{{/*
An app can send its pod name as service.name, so each new pod is a new service. k8s_attributes sets
service.name only when it is missing, so we move the sent name aside before k8s_attributes. We put it
back when it is not the pod name.
*/}}
{{- define "opentelemetry-collectors.serviceNameAside" -}}
error_mode: ignore
{{- range list "trace" "metric" "log" "profile" }}
{{ . }}_statements:
  - context: resource
    conditions:
      - attributes["service.name"] != nil and attributes["service.name"] != ""
    statements:
      - set(attributes["service.name.sent"], attributes["service.name"])
      - delete_key(attributes, "service.name")
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.serviceNameRestore" -}}
error_mode: ignore
{{- range list "trace" "metric" "log" "profile" }}
{{ . }}_statements:
  - context: resource
    conditions:
      - attributes["service.name.sent"] != nil
    statements:
      - set(attributes["service.name"], attributes["service.name.sent"]) where attributes["service.name"] == nil or attributes["service.name"] == "" or attributes["service.name.sent"] != attributes["k8s.pod.name"]
      - delete_key(attributes, "service.name.sent")
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.secretMask" -}}
error_mode: ignore
log_statements:
  - context: log
    conditions:
      - IsString(log.body)
    statements:
      - replace_pattern(log.body, "AKIA[A-Z2-7]{16}\\b", "[REDACTED:aws-access-key-id]")
      - replace_pattern(log.body, "ASIA[A-Z2-7]{16}\\b", "[REDACTED:aws-access-key-id]")
      - replace_pattern(log.body, "(ecret_?[Aa]ccess_?[Kk]ey[\"']?\\s*[:=]\\s*[\"']?)[A-Za-z0-9/+]{40}", "$1[REDACTED:aws-secret-access-key]")
      - replace_pattern(log.body, "(ECRET_ACCESS_KEY[\"']?\\s*[:=]\\s*[\"']?)[A-Za-z0-9/+]{40}", "$1[REDACTED:aws-secret-access-key]")
      - replace_pattern(log.body, "gh[pousr]_[A-Za-z0-9]{36}\\b", "[REDACTED:github-token]")
      - replace_pattern(log.body, "github_pat_[A-Za-z0-9]{22}_[A-Za-z0-9]{59}\\b", "[REDACTED:github-token]")
      - replace_pattern(log.body, "gl(?:pat|dt|rt)-[0-9A-Za-z_-]{20,}", "[REDACTED:gitlab-token]")
      - replace_pattern(log.body, "xox[abposr]-[0-9A-Za-z-]{10,}", "[REDACTED:slack-token]")
      - replace_pattern(log.body, "(hooks\\.slack\\.com/(?:services|workflows|triggers)/)[A-Za-z0-9+/]{20,}", "$1[REDACTED:slack-webhook]")
      - replace_pattern(log.body, "AIza[0-9A-Za-z_-]{35}", "[REDACTED:google-api-key]")
      - replace_pattern(log.body, "-----BEGIN[ A-Z0-9_-]{0,100}PRIVATE KEY(?:[ ]BLOCK)?-----[\\s\\S]*?(?:-----END[ A-Z0-9_-]{0,100}PRIVATE KEY(?:[ ]BLOCK)?-----|$)", "[REDACTED:private-key]")
      - replace_pattern(log.body, "eyJ[A-Za-z0-9_-]{10,}\\.eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}", "[REDACTED:jwt]")
      - replace_pattern(log.body, "(://[^:@/\\s\"'<>]*):[^@/\\s\"'<>]+@", "$1:[REDACTED:url-password]@")
      - replace_pattern(log.body, "(uthorization[\"']?\\s*[:=]\\s*[\"']?(?:[Bb]earer|[Bb]asic|[Tt]oken|[Aa]pi[Kk]ey)\\s+)[A-Za-z0-9._~+/=-]{16,}", "$1[REDACTED:authorization]")
      - replace_pattern(log.body, "(earer\\s+)[A-Za-z0-9._~+/-]{20,}=*", "$1[REDACTED:bearer-token]")
      - replace_pattern(log.body, "(AccountKey=)[A-Za-z0-9+/]{86}==", "$1[REDACTED:azure-storage-key]")
      - replace_pattern(log.body, "(sig=)[A-Za-z0-9%+/=]{40,}", "$1[REDACTED:azure-sas-signature]")
{{- end }}

{{/*
The statements of secretMask for log attributes. Takes the list of attributes.
*/}}
{{- define "opentelemetry-collectors.secretMaskAttributes" -}}
{{- $mask := include "opentelemetry-collectors.secretMask" . | trimPrefix "error_mode: ignore\nlog_statements:\n" }}
{{- range . }}
{{ $mask | replace "log.body" (printf "log.attributes[%q]" .) }}
{{- end }}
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
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\[\\d+\\] (?:\\d{4}/\\d{2}/\\d{2} \\d{2}:\\d{2}:\\d{2}\\.\\d+ )?\\[(?P<level>TRC|DBG|INF|WRN|ERR|FTL)\\](?:\\s|$)"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\{\"t\":\\{\"\\$date\":\"[^\"]+\"\\},\"s\":\"(?P<level>[FEWI]|D[1-5])\""), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\d+:[XCSM] \\d{1,2} [A-Z][a-z]{2} \\d{4} \\d{2}:\\d{2}:\\d{2}\\.\\d{3} (?P<level>[.*#-]) "), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^(?:\\x1b\\[[\\d;]*m)?\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}\\.\\d+[+-]\\d{2}:\\d{2} \\[(?P<level>debug|info|notice|warning|error|critical|alert|emergency)\\] <"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\[\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2},\\d{3}\\] (?P<level>TRACE|DEBUG|INFO|WARN|ERROR|FATAL) "), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\d{4}-\\d{2}-\\d{2}[ T] ?\\d{1,2}:\\d{2}:\\d{2}(?:\\.\\d+Z?)?(?:[+-]\\d{2}:\\d{2})? (?:\\d+ )?\\[(?P<level>ERROR|Warning|Note|System)\\] "), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "^\\s*\\{(?:.*?[{,])?\\s*\"(?i:level|severity|lvl|levelname|level_name|_level_name|loglevel|@l)\"\\s*:\\s*\"(?P<level>[A-Za-z]+)\""), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - merge_maps(log.cache, ExtractPatterns(log.body, "(?:^|\\s)(?i:level|severity|lvl|loglevel)=\"?(?P<level>[A-Za-z]+)"), "insert") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body)
      - set(log.cache["level"], "information") where log.cache["level"] == nil and log.severity_number == SEVERITY_NUMBER_UNSPECIFIED and IsString(log.body) and IsMatch(log.body, "^\\{\"@t\":")
      - set(log.severity_number, SEVERITY_NUMBER_TRACE) where IsMatch(log.cache["level"], "(?i)^(trace[1-8]?|trac|trc|trce|vrb|verbose|finest|silly|10)$")
      - set(log.severity_number, SEVERITY_NUMBER_DEBUG) where IsMatch(log.cache["level"], "(?i)^(debug[1-5]?|d[1-5]|debu|dbg|dbug|finer|20|\\.)$")
      - set(log.severity_number, SEVERITY_NUMBER_DEBUG2) where IsMatch(log.cache["level"], "(?i)^(fine|-)$")
      - set(log.severity_number, SEVERITY_NUMBER_DEBUG3) where IsMatch(log.cache["level"], "(?i)^config$")
      - set(log.severity_number, SEVERITY_NUMBER_INFO) where IsMatch(log.cache["level"], "(?i)^(i|info|inf|information|informational|log|note|system|http|30)$")
      - set(log.severity_number, SEVERITY_NUMBER_INFO2) where IsMatch(log.cache["level"], "(?i)^(notice|\\*)$")
      - set(log.severity_number, SEVERITY_NUMBER_WARN) where IsMatch(log.cache["level"], "(?i)^(w|warn|warning|wrn|40|\\#)$")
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

{{- define "opentelemetry-collectors.resourceStatements" -}}
{{- if ne .signal "profiles" }}
{{- range .root.Values.droppedResourceAttributes }}
- delete_key(resource.attributes, {{ . | quote }})
{{- end }}
{{- end }}
- set(resource.attributes["deployment.environment.name"], resource.attributes["deployment.environment"]) where resource.attributes["deployment.environment.name"] == nil and resource.attributes["deployment.environment"] != nil
- set(resource.attributes["telemetry.distro.version"], resource.attributes["telemetry.auto.version"]) where resource.attributes["telemetry.distro.version"] == nil and resource.attributes["telemetry.auto.version"] != nil
- set(resource.attributes["container.runtime.name"], resource.attributes["container.runtime"]) where resource.attributes["container.runtime.name"] == nil and resource.attributes["container.runtime"] != nil
{{- if has .signal (list "logs" "profiles") }}
- delete_key(resource.attributes, "host.name") where (resource.attributes["k8s.pod.name"] != nil)
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.spanStatements" -}}
- set(span.attributes["http.request.method"], span.attributes["http.method"]) where span.attributes["http.request.method"] == nil and span.attributes["http.method"] != nil
- set(span.attributes["http.response.status_code"], Int(span.attributes["http.status_code"])) where span.attributes["http.response.status_code"] == nil and span.attributes["http.status_code"] != nil
- set(span.attributes["rpc.grpc.status_code"], Int(span.attributes["grpc.status_code"])) where span.attributes["rpc.grpc.status_code"] == nil and span.attributes["grpc.status_code"] != nil
- set(span.attributes["rpc.system.name"], span.attributes["rpc.system"]) where span.attributes["rpc.system.name"] == nil and span.attributes["rpc.system"] != nil
- set(span.attributes["rpc.status_code"], span.attributes["rpc.response.status_code"]) where span.attributes["rpc.status_code"] == nil and span.attributes["rpc.response.status_code"] != nil
- set(span.attributes["rpc.status_code"], "OK") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 0
- set(span.attributes["rpc.status_code"], "CANCELLED") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 1
- set(span.attributes["rpc.status_code"], "UNKNOWN") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 2
- set(span.attributes["rpc.status_code"], "INVALID_ARGUMENT") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 3
- set(span.attributes["rpc.status_code"], "DEADLINE_EXCEEDED") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 4
- set(span.attributes["rpc.status_code"], "NOT_FOUND") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 5
- set(span.attributes["rpc.status_code"], "ALREADY_EXISTS") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 6
- set(span.attributes["rpc.status_code"], "PERMISSION_DENIED") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 7
- set(span.attributes["rpc.status_code"], "RESOURCE_EXHAUSTED") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 8
- set(span.attributes["rpc.status_code"], "FAILED_PRECONDITION") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 9
- set(span.attributes["rpc.status_code"], "ABORTED") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 10
- set(span.attributes["rpc.status_code"], "OUT_OF_RANGE") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 11
- set(span.attributes["rpc.status_code"], "UNIMPLEMENTED") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 12
- set(span.attributes["rpc.status_code"], "INTERNAL") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 13
- set(span.attributes["rpc.status_code"], "UNAVAILABLE") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 14
- set(span.attributes["rpc.status_code"], "DATA_LOSS") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 15
- set(span.attributes["rpc.status_code"], "UNAUTHENTICATED") where span.attributes["rpc.status_code"] == nil and Int(span.attributes["rpc.grpc.status_code"]) == 16
- set(span.attributes["url.full"], span.attributes["http.url"]) where span.attributes["url.full"] == nil and span.attributes["http.url"] != nil and span.kind == SPAN_KIND_CLIENT
- set(span.attributes["url.scheme"], span.attributes["http.scheme"]) where span.attributes["url.scheme"] == nil and span.attributes["http.scheme"] != nil
- set(span.attributes["url.path"], ExtractPatterns(span.attributes["http.target"], "^(?P<path>[^?]*)")["path"]) where span.attributes["url.path"] == nil and span.attributes["http.target"] != nil
- set(span.attributes["url.query"], ExtractPatterns(span.attributes["http.target"], "\\?(?P<query>.*)$")["query"]) where span.attributes["url.query"] == nil and span.attributes["http.target"] != nil and IsMatch(span.attributes["http.target"], "\\?")
- set(span.cache["url"], URL(span.attributes["http.url"])) where span.attributes["http.url"] != nil and span.attributes["url.path"] == nil and span.kind == SPAN_KIND_SERVER
- set(span.attributes["url.path"], span.cache["url"]["url.path"]) where span.cache["url"]["url.path"] != nil
- set(span.attributes["url.query"], span.cache["url"]["url.query"]) where span.attributes["url.query"] == nil and span.cache["url"]["url.query"] != nil
- set(span.attributes["url.scheme"], span.cache["url"]["url.scheme"]) where span.attributes["url.scheme"] == nil and span.cache["url"]["url.scheme"] != nil
- set(span.attributes["server.address"], span.attributes["net.host.name"]) where span.attributes["server.address"] == nil and span.attributes["net.host.name"] != nil and span.kind == SPAN_KIND_SERVER
- set(span.attributes["server.port"], Int(span.attributes["net.host.port"])) where span.attributes["server.port"] == nil and span.attributes["net.host.port"] != nil and span.kind == SPAN_KIND_SERVER
- set(span.attributes["server.address"], span.attributes["net.peer.name"]) where span.attributes["server.address"] == nil and span.attributes["net.peer.name"] != nil and (span.kind == SPAN_KIND_CLIENT or span.kind == SPAN_KIND_PRODUCER or span.kind == SPAN_KIND_CONSUMER)
- set(span.attributes["server.port"], Int(span.attributes["net.peer.port"])) where span.attributes["server.port"] == nil and span.attributes["net.peer.port"] != nil and span.kind == SPAN_KIND_CLIENT
- set(span.attributes["client.address"], span.attributes["http.client_ip"]) where span.attributes["client.address"] == nil and span.attributes["http.client_ip"] != nil
- delete_key(span.attributes, "client.address") where IsMatch(span.attributes["client.address"], ",")
- set(span.attributes["network.peer.address"], span.attributes["net.sock.peer.addr"]) where span.attributes["network.peer.address"] == nil and span.attributes["net.sock.peer.addr"] != nil
- set(span.attributes["network.peer.port"], Int(span.attributes["net.sock.peer.port"])) where span.attributes["network.peer.port"] == nil and span.attributes["net.sock.peer.port"] != nil
- set(span.attributes["user_agent.original"], span.attributes["http.user_agent"]) where span.attributes["user_agent.original"] == nil and span.attributes["http.user_agent"] != nil
- set(span.attributes["http.request.body.size"], Int(span.attributes["http.request_content_length"])) where span.attributes["http.request.body.size"] == nil and span.attributes["http.request_content_length"] != nil
- set(span.attributes["http.response.body.size"], Int(span.attributes["http.response_content_length"])) where span.attributes["http.response.body.size"] == nil and span.attributes["http.response_content_length"] != nil
- set(span.attributes["db.system.name"], span.attributes["db.system"]) where span.attributes["db.system.name"] == nil and span.attributes["db.system"] != nil
- set(span.attributes["db.namespace"], span.attributes["db.name"]) where span.attributes["db.namespace"] == nil and span.attributes["db.name"] != nil
- set(span.attributes["db.query.text"], span.attributes["db.statement"]) where span.attributes["db.query.text"] == nil and span.attributes["db.statement"] != nil
- set(span.attributes["db.operation.name"], span.attributes["db.operation"]) where span.attributes["db.operation.name"] == nil and span.attributes["db.operation"] != nil
- set(span.attributes["db.collection.name"], span.attributes["db.sql.table"]) where span.attributes["db.collection.name"] == nil and span.attributes["db.sql.table"] != nil
- set(span.attributes["db.collection.name"], span.attributes["db.mongodb.collection"]) where span.attributes["db.collection.name"] == nil and span.attributes["db.mongodb.collection"] != nil
- set(span.attributes["db.collection.name"], span.attributes["db.cassandra.table"]) where span.attributes["db.collection.name"] == nil and span.attributes["db.cassandra.table"] != nil
- set(span.attributes["db.collection.name"], span.attributes["db.cosmosdb.container"]) where span.attributes["db.collection.name"] == nil and span.attributes["db.cosmosdb.container"] != nil
- set(span.attributes["messaging.destination.name"], span.attributes["messaging.destination"]) where span.attributes["messaging.destination.name"] == nil and span.attributes["messaging.destination"] != nil
- set(span.attributes["messaging.system.name"], span.attributes["messaging.system"]) where span.attributes["messaging.system.name"] == nil and span.attributes["messaging.system"] != nil
- set(span.attributes["messaging.operation.name"], span.attributes["messaging.operation"]) where span.attributes["messaging.operation.name"] == nil and span.attributes["messaging.operation"] != nil
- set(span.attributes["db.system.name"], "softwareag.adabas") where span.attributes["db.system.name"] == "adabas"
- set(span.attributes["db.system.name"], "intersystems.cache") where span.attributes["db.system.name"] == "intersystems_cache"
- set(span.attributes["db.system.name"], "azure.cosmosdb") where span.attributes["db.system.name"] == "cosmosdb"
- set(span.attributes["db.system.name"], "ibm.db2") where span.attributes["db.system.name"] == "db2"
- set(span.attributes["db.system.name"], "aws.dynamodb") where span.attributes["db.system.name"] == "dynamodb"
- set(span.attributes["db.system.name"], "firebirdsql") where span.attributes["db.system.name"] == "firebird"
- set(span.attributes["db.system.name"], "h2database") where span.attributes["db.system.name"] == "h2"
- set(span.attributes["db.system.name"], "sap.hana") where span.attributes["db.system.name"] == "hanadb"
- set(span.attributes["db.system.name"], "ibm.informix") where span.attributes["db.system.name"] == "informix"
- set(span.attributes["db.system.name"], "actian.ingres") where span.attributes["db.system.name"] == "ingres"
- set(span.attributes["db.system.name"], "sap.maxdb") where span.attributes["db.system.name"] == "maxdb"
- set(span.attributes["db.system.name"], "microsoft.sql_server") where span.attributes["db.system.name"] == "mssql"
- set(span.attributes["db.system.name"], "ibm.netezza") where span.attributes["db.system.name"] == "netezza"
- set(span.attributes["db.system.name"], "oracle.db") where span.attributes["db.system.name"] == "oracle"
- set(span.attributes["db.system.name"], "aws.redshift") where span.attributes["db.system.name"] == "redshift"
- set(span.attributes["db.system.name"], "gcp.spanner") where span.attributes["db.system.name"] == "spanner"
- set(span.attributes["rpc.system.name"], "dubbo") where span.attributes["rpc.system.name"] == "apache_dubbo"
- set(span.attributes["rpc.system.name"], "connectrpc") where span.attributes["rpc.system.name"] == "connect_rpc"
- set(span.attributes["rpc.status_code"], span.attributes["rpc.connect_rpc.error_code"]) where span.attributes["rpc.status_code"] == nil and span.attributes["rpc.connect_rpc.error_code"] != nil
- set(span.attributes["code.function.name"], Concat([span.attributes["code.namespace"], span.attributes["code.function"]], ".")) where span.attributes["code.function.name"] == nil and span.attributes["code.namespace"] != nil and span.attributes["code.function"] != nil
- set(span.attributes["code.function.name"], span.attributes["code.function"]) where span.attributes["code.function.name"] == nil and span.attributes["code.function"] != nil
- set(span.attributes["code.file.path"], span.attributes["code.filepath"]) where span.attributes["code.file.path"] == nil and span.attributes["code.filepath"] != nil
- set(span.attributes["code.line.number"], span.attributes["code.lineno"]) where span.attributes["code.line.number"] == nil and span.attributes["code.lineno"] != nil
- set(span.attributes["code.column.number"], span.attributes["code.column"]) where span.attributes["code.column.number"] == nil and span.attributes["code.column"] != nil
- set(span.attributes["network.peer.address"], span.attributes["net.peer.ip"]) where span.attributes["network.peer.address"] == nil and span.attributes["net.peer.ip"] != nil
- set(span.attributes["network.local.address"], span.attributes["net.host.ip"]) where span.attributes["network.local.address"] == nil and span.attributes["net.host.ip"] != nil
- set(span.attributes["network.local.address"], span.attributes["net.sock.host.addr"]) where span.attributes["network.local.address"] == nil and span.attributes["net.sock.host.addr"] != nil
- set(span.attributes["network.local.port"], span.attributes["net.sock.host.port"]) where span.attributes["network.local.port"] == nil and span.attributes["net.sock.host.port"] != nil
- set(span.attributes["network.transport"], span.attributes["net.transport"]) where span.attributes["network.transport"] == nil and span.attributes["net.transport"] != nil
- set(span.attributes["network.transport"], "tcp") where span.attributes["network.transport"] == "ip_tcp"
- set(span.attributes["network.transport"], "udp") where span.attributes["network.transport"] == "ip_udp"
- set(span.attributes["network.protocol.name"], span.attributes["net.protocol.name"]) where span.attributes["network.protocol.name"] == nil and span.attributes["net.protocol.name"] != nil
- set(span.attributes["network.protocol.version"], span.attributes["net.protocol.version"]) where span.attributes["network.protocol.version"] == nil and span.attributes["net.protocol.version"] != nil
- set(span.attributes["network.protocol.name"], "http") where span.attributes["network.protocol.name"] == nil and IsMatch(span.attributes["http.flavor"], "^[123]\\.[01]$")
- set(span.attributes["network.protocol.version"], span.attributes["http.flavor"]) where span.attributes["network.protocol.version"] == nil and IsMatch(span.attributes["http.flavor"], "^1\\.[01]$")
- set(span.attributes["network.protocol.version"], "2") where span.attributes["network.protocol.version"] == nil and span.attributes["http.flavor"] == "2.0"
- set(span.attributes["network.protocol.version"], "3") where span.attributes["network.protocol.version"] == nil and span.attributes["http.flavor"] == "3.0"
- set(span.attributes["messaging.operation.type"], span.attributes["messaging.operation"]) where span.attributes["messaging.operation.type"] == nil and span.attributes["messaging.operation"] != nil
- set(span.kind, SPAN_KIND_CLIENT) where span.kind == SPAN_KIND_CONSUMER and span.attributes["messaging.operation.type"] == "receive" and Len(span.links) > 0
- set(span.attributes["messaging.message.id"], span.attributes["messaging.message_id"]) where span.attributes["messaging.message.id"] == nil and span.attributes["messaging.message_id"] != nil
- set(span.attributes["messaging.message.conversation_id"], span.attributes["messaging.conversation_id"]) where span.attributes["messaging.message.conversation_id"] == nil and span.attributes["messaging.conversation_id"] != nil
- set(span.attributes["messaging.message.body.size"], span.attributes["messaging.message_payload_size_bytes"]) where span.attributes["messaging.message.body.size"] == nil and span.attributes["messaging.message_payload_size_bytes"] != nil
- set(span.attributes["messaging.destination.partition.id"], String(span.attributes["messaging.kafka.destination.partition"])) where span.attributes["messaging.destination.partition.id"] == nil and span.attributes["messaging.kafka.destination.partition"] != nil
- set(span.attributes["messaging.rabbitmq.destination.routing_key"], span.attributes["messaging.rabbitmq.routing_key"]) where span.attributes["messaging.rabbitmq.destination.routing_key"] == nil and span.attributes["messaging.rabbitmq.routing_key"] != nil
- set(span.attributes["http.request.resend_count"], span.attributes["http.resend_count"]) where span.attributes["http.request.resend_count"] == nil and span.attributes["http.resend_count"] != nil
- set(span.cache["peer"], ExtractPatterns(span.attributes["peer.address"], "^\\[?(?P<host>[0-9A-Fa-f:.]+?)\\]?:(?P<port>[0-9]+)$")) where span.attributes["network.peer.address"] == nil and IsMatch(span.attributes["peer.address"], "^([0-9.]+|\\[[0-9A-Fa-f:.]+\\]):[0-9]+$")
- set(span.attributes["network.peer.address"], span.cache["peer"]["host"]) where span.cache["peer"]["host"] != nil
- set(span.attributes["network.peer.port"], Int(span.cache["peer"]["port"])) where span.attributes["network.peer.port"] == nil and span.cache["peer"]["port"] != nil
- set(span.attributes["network.peer.address"], span.attributes["peer.address"]) where span.attributes["network.peer.address"] == nil and IsMatch(span.attributes["peer.address"], "^([0-9.]+|[0-9A-Fa-f.]*(:[0-9A-Fa-f.]*){2,})$")
- set(span.attributes["user_agent.original"], span.attributes["user_agent"]) where span.attributes["user_agent.original"] == nil and span.attributes["user_agent"] != nil and span.attributes["user_agent"] != "-"
- set(span.attributes["network.protocol.name"], "http") where span.attributes["network.protocol.name"] == nil and IsMatch(span.attributes["http.protocol"], "^HTTP/[0-9.]+$")
- set(span.attributes["network.protocol.version"], ExtractPatterns(span.attributes["http.protocol"], "^HTTP/(?P<version>[0-9.]+)$")["version"]) where span.attributes["network.protocol.version"] == nil and IsMatch(span.attributes["http.protocol"], "^HTTP/[0-9.]+$")
- set(span.attributes["http.request.body.size"], Int(span.attributes["request_size"])) where span.attributes["http.request.body.size"] == nil and span.attributes["request_size"] != nil
- set(span.attributes["http.response.body.size"], Int(span.attributes["response_size"])) where span.attributes["http.response.body.size"] == nil and span.attributes["response_size"] != nil
- set(span.attributes["http.request.header.x-request-id"], [span.attributes["guid:x-request-id"]]) where span.attributes["http.request.header.x-request-id"] == nil and span.attributes["guid:x-request-id"] != nil
- set(span.attributes["db.system.name"], "postgresql") where span.attributes["db.system.name"] == nil and span.attributes["dbutil_dialect"] == "postgres"
- set(span.attributes["db.system.name"], "mysql") where span.attributes["db.system.name"] == nil and span.attributes["dbutil_dialect"] == "mysql"
- set(span.attributes["db.system.name"], "sqlite") where span.attributes["db.system.name"] == nil and span.attributes["dbutil_dialect"] == "sqlite"
- set(span.attributes["db.query.summary"], span.attributes["dbutil_template"]) where span.attributes["db.query.summary"] == nil and span.attributes["dbutil_template"] != nil
- set(span.attributes["server.address"], span.attributes["network.local.address"]) where span.attributes["server.address"] == nil and scope.name == "io.quarkus.opentelemetry" and span.kind == SPAN_KIND_CLIENT and span.attributes["db.system.name"] == "redis" and IsMatch(span.attributes["network.local.address"], "[A-Za-z]") and not IsMatch(span.attributes["network.local.address"], ":")
- replace_pattern(span.attributes["server.address"], "^p:", "") where span.attributes["db.system.name"] == "mysql" and IsMatch(span.attributes["server.address"], "^p:")
- set(span.attributes["server.service.name"], span.attributes["peer.service"]) where span.attributes["server.service.name"] == nil and span.attributes["peer.service"] != nil and (span.kind == SPAN_KIND_CLIENT or span.kind == SPAN_KIND_PRODUCER or span.kind == SPAN_KIND_CONSUMER)
- set(span.attributes["client.service.name"], span.attributes["peer.service"]) where span.attributes["client.service.name"] == nil and span.attributes["peer.service"] != nil and span.kind == SPAN_KIND_SERVER
- set(span.attributes["server.address"], ExtractPatterns(span.attributes["server.address"], "^(?P<host>[^:]+):\\d+$")["host"]) where IsMatch(span.attributes["server.address"], "^[^:]+:\\d+$")
- set(span.cache["address"], span.attributes["server.address"]) where span.attributes["server.address"] != nil and not IsMatch(span.attributes["server.address"], "^([A-Za-z0-9-]+\\.)*[A-Za-z][A-Za-z0-9-]*\\.?$")
- set(span.attributes["network.peer.address"], span.cache["address"]) where span.cache["address"] != nil and span.attributes["network.peer.address"] == nil and (span.kind == SPAN_KIND_CLIENT or span.kind == SPAN_KIND_PRODUCER or span.kind == SPAN_KIND_CONSUMER)
- set(span.attributes["network.local.address"], span.cache["address"]) where span.cache["address"] != nil and span.attributes["network.local.address"] == nil and span.kind == SPAN_KIND_SERVER
- delete_key(span.attributes, "server.address") where span.cache["address"] != nil
- delete_key(span.attributes, "server.address") where span.kind != SPAN_KIND_CLIENT and span.kind != SPAN_KIND_PRODUCER and span.attributes["server.address"] == resource.attributes["k8s.pod.name"]
- set(span.cache["full_url"], URL(span.attributes["url.full"])) where span.attributes["server.address"] == nil and span.attributes["url.full"] != nil and span.kind == SPAN_KIND_CLIENT
- set(span.attributes["server.address"], span.cache["full_url"]["url.domain"]) where span.attributes["server.address"] == nil and IsMatch(span.cache["full_url"]["url.domain"], "^([A-Za-z0-9-]+\\.)*[A-Za-z][A-Za-z0-9-]*\\.?$")
- set(span.attributes["server.service.name"], span.attributes["server.address"]) where span.attributes["server.service.name"] == nil and span.attributes["server.address"] != nil and (span.kind == SPAN_KIND_CLIENT or span.kind == SPAN_KIND_PRODUCER or (span.kind == SPAN_KIND_CONSUMER and span.attributes["server.address"] != resource.attributes["service.name"]))
- set(span.attributes["peer.service"], span.attributes["server.service.name"]) where span.attributes["peer.service"] == nil and span.attributes["server.service.name"] != nil and (span.kind == SPAN_KIND_CLIENT or span.kind == SPAN_KIND_PRODUCER or span.kind == SPAN_KIND_CONSUMER)
- set(span.attributes["db.operation.name"], ConvertCase(ExtractPatterns(span.attributes["db.query.text"], "^\\s*(?P<operation>[A-Za-z]+)")["operation"], "upper")) where span.attributes["db.operation.name"] == nil and IsMatch(span.attributes["db.query.text"], "^\\s*[A-Za-z]")
- set(span.kind, SPAN_KIND_INTERNAL) where span.kind == SPAN_KIND_CLIENT and span.attributes["db.system.name"] != nil and span.attributes["db.operation.name"] == nil and span.attributes["db.query.text"] == nil and span.attributes["db.query.summary"] == nil and span.attributes["db.collection.name"] == nil and IsMatch(span.name, "(?i)(^|[.\\s-])(connect|open)$|(::|_)p?connect$|^(PDO|mysqli)::__construct$")
- set(span.kind, SPAN_KIND_INTERNAL) where span.kind == SPAN_KIND_CLIENT and scope.name == "mongodb" and span.attributes["db.system.name"] == "mongodb" and span.attributes["server.service.name"] == nil
- set(span.kind, SPAN_KIND_INTERNAL) where span.kind == SPAN_KIND_CLIENT and IsMatch(span.attributes["db.system.name"], "^(redis|valkey)$") and span.attributes["server.service.name"] == nil and IsMatch(span.attributes["db.operation.name"], "(?i)^(HELLO|AUTH|CLIENT|READONLY|SELECT)($|\\s)")
- set(span.kind, SPAN_KIND_INTERNAL) where span.kind == SPAN_KIND_CLIENT and span.attributes["db.system.name"] != nil and span.attributes["server.address"] == nil and span.attributes["network.peer.address"] == nil and ((span.attributes["server.port"] == 0 and span.status.code != STATUS_CODE_ERROR) or ((span.attributes["server.port"] == nil or span.attributes["server.port"] == 0) and span.attributes["db.system.name"] == "other_sql"))
- set(span.attributes["messaging.destination.temporary"], true) where span.attributes["messaging.system.name"] == "nats" and (IsMatch(span.attributes["messaging.destination.name"], "^_INBOX\\.") or (span.attributes["messaging.destination.name"] == "inbox" and span.attributes["messaging.destination.temporary"] == "true"))
- set(span.kind, SPAN_KIND_INTERNAL) where (span.kind == SPAN_KIND_PRODUCER or span.kind == SPAN_KIND_CONSUMER) and span.attributes["messaging.system.name"] == "nats" and IsMatch(span.attributes["messaging.destination.name"], "^\\$JS\\.") and not IsMatch(span.attributes["messaging.destination.name"], "^\\$JS\\.API\\.(DIRECT|STREAM\\.MSG)\\.GET\\.")
- set(span.kind, SPAN_KIND_INTERNAL) where span.kind == SPAN_KIND_CONSUMER and span.attributes["messaging.destination.temporary"] == true
- set(span.kind, SPAN_KIND_INTERNAL) where span.kind == SPAN_KIND_SERVER and scope.name == "next.js" and (span.flags == 256 or span.flags == 257) and span.parent_span_id != SpanID(0x0000000000000000)
- set(span.attributes["error.type"], String(span.attributes["http.response.status_code"])) where span.attributes["error.type"] == nil and span.status.code == STATUS_CODE_ERROR and span.attributes["http.response.status_code"] >= 400
- set(span.name, span.attributes["messaging.operation.name"]) where span.attributes["messaging.system.name"] == "nats" and span.attributes["messaging.destination.template"] == nil and span.attributes["messaging.operation.name"] != nil and span.attributes["messaging.destination.name"] != nil and Index(span.name, span.attributes["messaging.destination.name"]) >= 0
- set_semconv_span_name("1.45.0") where span.attributes["messaging.system.name"] == nil or span.attributes["messaging.destination.template"] != nil
- delete_key(span.attributes, "enduser.id")
- delete_key(span.attributes, "enduser.role")
- delete_key(span.attributes, "enduser.scope")
- delete_key(span.attributes, "user.email")
- delete_key(span.attributes, "user.full_name")
- delete_key(span.attributes, "user.hash")
- delete_key(span.attributes, "user.id")
- delete_key(span.attributes, "user.name")
- delete_key(span.attributes, "user.roles")
- delete_key(span.attributes, "db.system")
- delete_key(span.attributes, "db.name")
{{- end }}

{{- define "opentelemetry-collectors.transform" -}}
error_mode: ignore
{{- if has "traces" .signals }}
trace_statements:
  - context: resource
    statements:
      {{- include "opentelemetry-collectors.resourceStatements" (dict "root" .root "signal" "traces") | trim | nindent 6 }}
  - context: span
    statements:
      {{- include "opentelemetry-collectors.spanStatements" .root | nindent 6 }}
{{- end }}
{{- if has "metrics" .signals }}
metric_statements:
  - context: resource
    statements:
      {{- include "opentelemetry-collectors.resourceStatements" (dict "root" .root "signal" "metrics") | trim | nindent 6 }}
{{- end }}
{{- if has "logs" .signals }}
log_statements:
  - context: resource
    statements:
      {{- include "opentelemetry-collectors.resourceStatements" (dict "root" .root "signal" "logs") | trim | nindent 6 }}
{{- end }}
{{- if has "profiles" .signals }}
profile_statements:
  - context: resource
    statements:
      {{- include "opentelemetry-collectors.resourceStatements" (dict "root" .root "signal" "profiles") | trim | nindent 6 }}
{{- end }}
{{- end }}
