{{/*
The label names and the source order are those of the k8s_attributes processor of the node collector.
*/}}
{{- define "opentelemetry-collectors.alloy.discovery" -}}
discovery.kubernetes "pods" {
  role = "pod"

  selectors {
    role  = "pod"
    field = "spec.nodeName=" + sys.env("K8S_NODE_NAME")
  }
}

discovery.relabel "pods" {
  targets = discovery.kubernetes.pods.targets

  rule {
    action        = "drop"
    source_labels = ["__meta_kubernetes_pod_phase"]
    regex         = "Pending|Succeeded|Failed"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_namespace"]
    target_label  = "k8s.namespace.name"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_annotation_resource_opentelemetry_io_service_namespace", "__meta_kubernetes_namespace"]
    separator     = ";"
    regex         = "^(?:;*)?([^;]+).*$"
    replacement   = "$1"
    target_label  = "service.namespace"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_container_name"]
    target_label  = "k8s.container.name"
  }
  // Kubernetes adds the label pod-template-hash only to the pods of a Deployment.
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_controller_kind", "__meta_kubernetes_pod_controller_name", "__meta_kubernetes_pod_label_pod_template_hash"]
    separator     = ";"
    regex         = "ReplicaSet;(.+)-[^-;]+;.+"
    target_label  = "k8s.deployment.name"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_controller_kind", "__meta_kubernetes_pod_controller_name"]
    separator     = ";"
    regex         = "ReplicaSet;(.+)"
    target_label  = "__tmp_replicaset_name"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_controller_kind", "__meta_kubernetes_pod_controller_name"]
    separator     = ";"
    regex         = "StatefulSet;(.+)"
    target_label  = "k8s.statefulset.name"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_controller_kind", "__meta_kubernetes_pod_controller_name"]
    separator     = ";"
    regex         = "DaemonSet;(.+)"
    target_label  = "k8s.daemonset.name"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_controller_kind", "__meta_kubernetes_pod_controller_name"]
    separator     = ";"
    regex         = "Job;(.+)"
    target_label  = "k8s.job.name"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_controller_kind", "__meta_kubernetes_pod_controller_name"]
    separator     = ";"
    regex         = "Job;(.+)-\\d{8}"
    target_label  = "k8s.cronjob.name"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_annotation_resource_opentelemetry_io_service_name", "__meta_kubernetes_pod_label_app_kubernetes_io_instance", "__meta_kubernetes_pod_label_app_kubernetes_io_name", "k8s.deployment.name", "__tmp_replicaset_name", "k8s.statefulset.name", "k8s.daemonset.name", "k8s.cronjob.name", "k8s.job.name", "__meta_kubernetes_pod_name"]
    separator     = ";"
    regex         = "^(?:;*)?([^;]+).*$"
    replacement   = "$1"
    target_label  = "service_name"
  }
  rule {
    action        = "replace"
    source_labels = ["service_name"]
    target_label  = "service.name"
  }
  // The version of an image is its tag, its digest, or both.
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_container_image"]
    regex         = "(?:.*/)?[^/:@]+:([^/@]+(?:@.+)?)"
    target_label  = "__tmp_image_version"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_container_image"]
    regex         = "(?:.*/)?[^/:@]+@(.+)"
    target_label  = "__tmp_image_version"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_annotation_resource_opentelemetry_io_service_version", "__meta_kubernetes_pod_label_app_kubernetes_io_version", "__tmp_image_version"]
    separator     = ";"
    regex         = "^(?:;*)?([^;]+).*$"
    replacement   = "$1"
    target_label  = "service.version"
  }
  {{- range .Values.alloy.resourceAnnotations }}
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_annotation_resource_opentelemetry_io_{{ regexReplaceAll "[^a-zA-Z0-9_]" . "_" }}"]
    target_label  = {{ . | quote }}
  }
  {{- end }}
  {{- if has "deployment.environment.name" .Values.alloy.resourceAnnotations }}
  // For a pod without the annotation of deployment.environment.name, the label has the value
  // of the annotation of the old key, deployment.environment.
  rule {
    action        = "replace"
    source_labels = ["deployment.environment.name", "__meta_kubernetes_pod_annotation_resource_opentelemetry_io_deployment_environment"]
    separator     = ";"
    regex         = ";(.+)"
    target_label  = "deployment.environment.name"
  }
  {{- end }}
}
{{- end }}

{{/*
All containers of a pod have the address of the pod, so the list does not contain k8s.container.name.
*/}}
{{- define "opentelemetry-collectors.alloy.podLabels" -}}
{{- $labels := list "k8s.namespace.name" "service.namespace" "k8s.deployment.name" "k8s.statefulset.name" "k8s.daemonset.name" "k8s.job.name" "k8s.cronjob.name" "service_name" "service.name" "service.version" }}
{{- concat $labels (.Values.alloy.resourceAnnotations | default list) | uniq | toJson }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.write" -}}
pyroscope.write "pyroscope" {
  external_labels = {
    "k8s.cluster.name" = {{ required "clusterName is required" .Values.clusterName | quote }},
    {{- range $key, $value := .Values.alloy.externalLabels }}
    {{ $key | quote }} = {{ $value | quote }},
    {{- end }}
  }

  endpoint {
    url = {{ required "alloy.pyroscope.endpoint is required" .Values.alloy.pyroscope.endpoint | quote }}
    {{- with .Values.alloy.pyroscope.tenant }}

    headers = {
      "X-Scope-OrgID" = {{ . | quote }},
    }
    {{- end }}
    {{- with .Values.alloy.pyroscope.basicAuth.username }}

    basic_auth {
      username = {{ . | quote }}
      password = sys.env("PYROSCOPE_BASIC_AUTH_PASSWORD")
    }
    {{- end }}
    {{- if .Values.alloy.pyroscope.insecureSkipVerify }}

    tls_config {
      insecure_skip_verify = true
    }
    {{- end }}
  }
}
{{- end }}

{{- define "opentelemetry-collectors.alloy.profileReceiver.config" -}}
{{- $v := .Values.alloy.profileReceiver -}}
{{- $podAddressRegex := regexQuoteMeta $v.podAddressLabel | replace "\\" "\\\\" -}}
logging {
  level  = "info"
  format = "logfmt"
}

{{ include "opentelemetry-collectors.alloy.discovery" . }}
{{- range $type := list "memory" "cpu" "goroutine" "block" "mutex" "fgprof" }}
{{- $annotation := printf "__meta_kubernetes_pod_annotation_profiles_grafana_com_%s" $type }}

discovery.relabel "pull_{{ $type }}" {
  targets = discovery.relabel.pods.output

  rule {
    action        = "keep"
    source_labels = ["{{ $annotation }}_scrape"]
    regex         = "true"
  }
  rule {
    action        = "drop"
    source_labels = ["__meta_kubernetes_pod_container_init"]
    regex         = "true"
  }
  // Without this rule, each container port of a pod without a port annotation is a target.
  rule {
    action        = "keep"
    source_labels = ["{{ $annotation }}_port_name", "{{ $annotation }}_port"]
    separator     = ""
    regex         = ".+"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_container_name"]
    target_label  = "__tmp_container"
  }
  rule {
    action        = "replace"
    source_labels = ["{{ $annotation }}_container"]
    regex         = "(.+)"
    target_label  = "__tmp_container"
  }
  rule {
    action        = "keepequal"
    source_labels = ["__meta_kubernetes_pod_container_name"]
    target_label  = "__tmp_container"
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_container_port_name"]
    target_label  = "__tmp_port"
  }
  rule {
    action        = "replace"
    source_labels = ["{{ $annotation }}_port_name"]
    regex         = "(.+)"
    target_label  = "__tmp_port"
  }
  rule {
    action        = "keepequal"
    source_labels = ["__meta_kubernetes_pod_container_port_name"]
    target_label  = "__tmp_port"
  }
  rule {
    action = "labeldrop"
    regex  = "__tmp_container|__tmp_port"
  }
  rule {
    action        = "replace"
    source_labels = ["{{ $annotation }}_port", "__meta_kubernetes_pod_ip"]
    regex         = "(\\d+);(([A-Fa-f0-9]{1,4}::?){1,7}[A-Fa-f0-9]{1,4})"
    replacement   = "[$2]:$1"
    target_label  = "__address__"
  }
  rule {
    action        = "replace"
    source_labels = ["{{ $annotation }}_port", "__meta_kubernetes_pod_ip"]
    regex         = "(\\d+);((([0-9]+?)(\\.|$)){4})"
    replacement   = "$2:$1"
    target_label  = "__address__"
  }
  rule {
    action        = "replace"
    source_labels = ["{{ $annotation }}_scheme"]
    regex         = "(https?)"
    target_label  = "__scheme__"
  }
  rule {
    action        = "replace"
    source_labels = ["{{ $annotation }}_path"]
    regex         = "(.+)"
    target_label  = "__profile_path__"
  }
}

pyroscope.scrape {{ $type | quote }} {
  targets    = discovery.relabel.pull_{{ $type }}.output
  forward_to = [pyroscope.relabel.pull.receiver]
  {{- if has $type (list "cpu" "fgprof") }}

  // With this gap, the next scrape does not start while the process in the pod still
  // records the profile of this scrape.
  scrape_interval          = "30s"
  delta_profiling_duration = "10s"
  {{- end }}

  profiling_config {
    {{- range $profile := list "memory" "process_cpu" "goroutine" "block" "mutex" "fgprof" }}
    profile.{{ $profile }} {
      enabled = {{ eq $profile (eq $type "cpu" | ternary "process_cpu" $type) }}
    }
    {{- end }}
  }
}
{{- end }}

// Without the labeldrop rule, each pod has its own series.
pyroscope.relabel "pull" {
  forward_to = [pyroscope.write.pyroscope.receiver]

  rule {
    action = "labeldrop"
    regex  = "instance"
  }
}

pyroscope.receive_http "push" {
  http {
    listen_address = "0.0.0.0"
    listen_port    = {{ $v.port }}
  }

  forward_to = [pyroscope.relabel.push_request.receiver]
}

// The labels of a pushed profile are taken from its pod, not from the SDK.
pyroscope.relabel "push_request" {
  forward_to = [pyroscope.enrich.push.receiver]

  rule {
    action = "labelkeep"
    regex  = "__name__|__delta__|__session_id__|{{ $podAddressRegex }}"
  }
}

discovery.relabel "push" {
  targets = discovery.relabel.pods.output

  // All pods in the host network of a node have the address of that node.
  rule {
    action        = "dropequal"
    source_labels = ["__meta_kubernetes_pod_ip"]
    target_label  = "__meta_kubernetes_pod_host_ip"
  }
  // A pushed profile does not contain the name of its container, so the version must not be
  // taken from the image of a container.
  rule {
    action       = "replace"
    target_label = "service.version"
    replacement  = ""
  }
  rule {
    action        = "replace"
    source_labels = ["__meta_kubernetes_pod_annotation_resource_opentelemetry_io_service_version", "__meta_kubernetes_pod_label_app_kubernetes_io_version"]
    separator     = ";"
    regex         = "^(?:;*)?([^;]+).*$"
    replacement   = "$1"
    target_label  = "service.version"
  }
}

pyroscope.enrich "push" {
  targets              = discovery.relabel.push.output
  target_match_label   = "__meta_kubernetes_pod_ip"
  profiles_match_label = {{ $v.podAddressLabel | quote }}
  labels_to_copy       = {{ include "opentelemetry-collectors.alloy.podLabels" . }}
  forward_to           = [pyroscope.relabel.push_pod.receiver]
}

// Without the keep rule, a profile that does not match a pod is stored without pod labels.
pyroscope.relabel "push_pod" {
  forward_to = [pyroscope.write.pyroscope.receiver]

  rule {
    action        = "keep"
    source_labels = ["k8s.namespace.name"]
    regex         = ".+"
  }
  rule {
    action = "labeldrop"
    regex  = "{{ $podAddressRegex }}"
  }
}

{{ include "opentelemetry-collectors.alloy.write" . }}
{{- end }}

{{- define "opentelemetry-collectors.alloy.profiler.config" -}}
logging {
  level  = "info"
  format = "logfmt"
}

{{ include "opentelemetry-collectors.alloy.discovery" . }}

discovery.relabel "ebpf" {
  targets = discovery.relabel.pods.output

  rule {
    action        = "keep"
    source_labels = ["__meta_kubernetes_pod_annotation_profiles_grafana_com_cpu_ebpf_enabled"]
    regex         = "true"
  }
}

pyroscope.ebpf "pods" {
  targets    = discovery.relabel.ebpf.output
  forward_to = [pyroscope.write.pyroscope.receiver]
  lazy_mode  = true

  // The pod does not mount the BPF file system that this option needs.
  obi_process_context_enabled = false
}

{{ include "opentelemetry-collectors.alloy.write" . }}
{{- end }}
