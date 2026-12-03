{{- define "node-sysctl.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "node-sysctl.fullname" -}}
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

{{- define "node-sysctl.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "node-sysctl.labels" -}}
helm.sh/chart: {{ include "node-sysctl.chart" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{ include "node-sysctl.selectorLabels" . }}
{{- end }}

{{/*
The DaemonSet selector is immutable: keep these labels only.
*/}}
{{- define "node-sysctl.selectorLabels" -}}
app.kubernetes.io/name: {{ include "node-sysctl.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "node-sysctl.image" -}}
{{- printf "%s:%s" .Values.image.repository (toString .Values.image.tag) | quote }}
{{- end }}
