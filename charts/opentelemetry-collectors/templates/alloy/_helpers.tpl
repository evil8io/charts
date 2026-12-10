{{- define "opentelemetry-collectors.alloy.image" -}}
{{- printf "%s:%s" .Values.alloy.image.repository .Values.alloy.image.tag }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.labels" -}}
helm.sh/chart: {{ include "opentelemetry-collectors.chart" .root }}
{{ include "opentelemetry-collectors.alloy.selectorLabels" . }}
app.kubernetes.io/version: {{ .root.Values.alloy.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.env" -}}
- name: K8S_NODE_NAME
  valueFrom:
    fieldRef:
      fieldPath: spec.nodeName
{{- if .Values.alloy.pyroscope.basicAuth.username }}
- name: PYROSCOPE_BASIC_AUTH_PASSWORD
  valueFrom:
    secretKeyRef:
      name: alloy-pyroscope
      key: password
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.affinity" -}}
{{- $expressions := list }}
{{- if .Values.aws.fargate.enabled }}
{{- range $key, $value := .Values.aws.fargate.nodeSelector }}
{{- $expressions = append $expressions (dict "key" $key "operator" "NotIn" "values" (list $value)) }}
{{- end }}
{{- end }}
{{- with concat $expressions (.Values.alloy.nodeAffinity | default list) }}
affinity:
  nodeAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      nodeSelectorTerms:
        - matchExpressions:
            {{- toYaml . | nindent 12 }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.podFields" -}}
{{- with .workload.priorityClassName }}
priorityClassName: {{ . }}
{{- end }}
{{- with .workload.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .workload.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- include "opentelemetry-collectors.alloy.affinity" .root }}
{{- with .workload.podSecurityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.checksum" -}}
{{- printf "%s%s" .config .root.Values.alloy.pyroscope.basicAuth.password | sha256sum }}
{{- end }}

{{/*
The Alloy pods do not use a cloud identity, so they do not need the instance metadata service.
*/}}
{{- define "opentelemetry-collectors.alloy.metadataEgressDeny" -}}
egressDeny:
  - toCIDR:
      - 169.254.169.254/32
      - fd00:ec2::254/128
{{- end }}
