{{- define "opentelemetry-gateway.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "opentelemetry-gateway.fullname" -}}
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

{{- define "opentelemetry-gateway.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "opentelemetry-gateway.labels" -}}
helm.sh/chart: {{ include "opentelemetry-gateway.chart" . }}
{{ include "opentelemetry-gateway.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "opentelemetry-gateway.selectorLabels" -}}
app.kubernetes.io/name: {{ include "opentelemetry-gateway.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Labels of the OpenTelemetryCollector objects. The operator copies them to the pod
template, so they exclude the chart version: a chart change alone does not restart
the collectors.
*/}}
{{- define "opentelemetry-gateway.collectorLabels" -}}
{{ include "opentelemetry-gateway.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Labels that the OpenTelemetry Operator sets on the pods of every collector.
The network policies select on them.
*/}}
{{- define "opentelemetry-gateway.otelOperatorLabels" -}}
app.kubernetes.io/component: opentelemetry-collector
app.kubernetes.io/managed-by: opentelemetry-operator
{{- end }}

{{/*
The signals. Each signal gets its own collector.
*/}}
{{- define "opentelemetry-gateway.signals" -}}
logs traces metrics profiles
{{- end }}

{{/*
Merges the base config and configOverrides.
*/}}
{{- define "opentelemetry-gateway.otelConfig" -}}
{{- $base := include "opentelemetry-gateway.baseConfig" . | fromYaml -}}
{{- if hasKey $base "Error" -}}
{{-   fail (printf "the collector config is not valid YAML: %s" $base.Error) -}}
{{- end -}}
{{- $merged := mustMergeOverwrite $base (.Values.configOverrides | default dict) -}}
{{- toYaml $merged -}}
{{- end -}}

{{- define "opentelemetry-gateway.logSeverity" -}}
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
