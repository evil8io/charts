# opentelemetry-collectors

[OpenTelemetry Collectors](https://opentelemetry.io/docs/collector/) that gather the telemetry of a Kubernetes cluster and send it as OTLP/HTTP to one endpoint, for example an OpenTelemetry gateway. Optional [Grafana Alloy](https://grafana.com/docs/alloy/) DaemonSets collect profiles and send them to Pyroscope.

- Collects logs, metrics, traces, Kubernetes events, and profiles.
- Adds Kubernetes and cloud metadata to every signal.
- Aligns span attributes with the current OpenTelemetry semantic conventions.
- Drops the spans of health checks and static files.
- Replaces secrets with a known format in log messages with `[REDACTED:<type>]`.

## Collectors

| Collector | Runs as | Collects |
|---|---|---|
| node | DaemonSet | OTLP from the pods on its node |
| node-scraper | DaemonSet | Container logs, kubelet and cAdvisor metrics, and the targets of ServiceMonitor, PodMonitor, Probe, and ScrapeConfig objects |
| cluster | StatefulSet | The kube-apiserver, the Fargate kubelets, and the targets of monitors with the label `target: opentelemetry-cluster-collector` |
| events | StatefulSet | Kubernetes events, as logs |
| cloudwatch | StatefulSet | CloudWatch log groups (off by default) |
| eventhub | Deployment | Diagnostic logs of Azure resources, from Event Hubs (off by default) |
| profile receiver | Alloy DaemonSet | Profiles that pods expose or push (off by default) |
| profiler | Alloy DaemonSet | eBPF CPU profiles (off by default) |

Pods send OTLP to the Service `<fullname>-node-collector`, on port 4317 (gRPC) or 4318 (HTTP).

## Updates

During an update, the pods on a node always have an OTLP endpoint. The new pod of the node collector is ready before the old pod stops. An OTLP/HTTP client that keeps its connection open can lose about 2 seconds of data.

The node-scraper collector continues each log file at its last position. A metrics target on the node can miss one scrape.

During an update, each node needs free capacity for a second pod of the node collector and of the profile receiver. On a full node, Kubernetes evicts a pod with a lower priority.

## Container logs

To exclude the container logs of a pod, set the label or the annotation `io.opentelemetry.discovery.logs/enabled: "false"` on the pod or on its namespace. For one container, set `io.opentelemetry.discovery.logs.<container>/enabled` on the pod. The value of a container has priority over the value of the pod. The value of the pod has priority over the value of the namespace.

## Other monitoring stacks

Use one source per cluster for the metrics of kube-state-metrics, the kubelet, cAdvisor, the kube-apiserver, and node-exporter. With a second source, for example kube-prometheus-stack, a query can count each object twice.

- With `kubeStateMetrics.enabled`, the node-scraper collector drops the metrics of another kube-state-metrics installation. It keeps the custom resource metrics with the default prefix `kube_customresource`. To add an object label to the metrics, set `kube-state-metrics.metricLabelsAllowlist` in this chart.
- With `nodeExporter.enabled`, disable each other node-exporter in the cluster. Each installation needs port 9100 of the node, so only one of the pods can run on a node.
- To use another node-exporter in place of the one in this chart, set `nodeExporter.enabled` to `false`. Then copy `podAnnotations`, `defaultArgs`, `extraArgs`, and `prometheus.monitor` from `prometheus-node-exporter` in the `values.yaml` of this chart to the other installation.
- When a Prometheus server in the cluster also writes to the backend, drop these metrics in its remote write configuration. For example, for the `Prometheus` object of kube-prometheus-stack:

```yaml
remoteWrite:
  - url: https://metrics.example.com/api/v1/push
    writeRelabelConfigs:
      - action: drop
        regex: (.+/)?(kube-state-metrics|kubelet|(kube-)?apiserver|node-exporter)
        sourceLabels: [job]
      # The results of the recording rules on these metrics.
      - action: drop
        regex: .*:(apiserver|container|kube|kubelet|node)_.+|apiserver_request:.+
        sourceLabels: [__name__]
```

## Profiles

- To pull the profiles of a pod, annotate it with `profiles.grafana.com/<type>.scrape: "true"` and `profiles.grafana.com/<type>.port_name` (or `.port`). The types are `memory`, `cpu`, `goroutine`, `block`, `mutex`, and `fgprof`. Optional fields are `path`, `scheme`, and `container`. Set `container` when a pod with more than one container uses `port`.
- To push profiles, send them from a Pyroscope SDK to the Service `alloy-profile-receiver`, with the IP address of the pod in the label `k8s.pod.ip`.
- To record eBPF CPU profiles of a pod, annotate it with `profiles.grafana.com/cpu.ebpf.enabled: "true"`.

## Prerequisites

- Kubernetes 1.30 or later.
- The [opentelemetry-operator](https://github.com/open-telemetry/opentelemetry-operator).
- The Prometheus Operator CRDs: `ServiceMonitor`, `PodMonitor`, `Probe`, and `ScrapeConfig`.
- On Azure, access from the collector pods to the instance metadata service at `169.254.169.254`.
- With `ciliumNetworkPolicy.enabled`, [Cilium](https://cilium.io/) and a cluster-wide Cilium policy that allows DNS.
- With `azure.eventhub.enabled`, the [Azure Workload Identity webhook](https://azure.github.io/azure-workload-identity/) and event hubs of the Standard tier or higher. The collector also needs a managed identity with the role `Azure Event Hubs Data Receiver` and a federated credential for the service account `<fullname>-eventhub`. With `azure.eventhub.autoscaling.keda.enabled`, also [KEDA](https://keda.sh/).
- For the profiler, a namespace that allows host PID, root, and the BPF capabilities.

## Usage

```yaml
clusterName: my-cluster
exporter:
  endpoint: https://otel-gateway.example.com
```

## Values

| Key | Default | Description |
|---|---|---|
| `clusterName` | `""` (required) | Name of the cluster. |
| `exporter.endpoint` | `""` (required) | OTLP/HTTP endpoint of the backend. |
| `exporter.tenant` | `""` | Tenant ID, sent as `X-Scope-OrgID`. |
| `exporter.insecureSkipVerify` | `false` | Skip the TLS verification of the endpoint. |
| `exporter.basicAuth.username`, `password` | `""` | Basic auth for the endpoint. |
| `image.repository`, `image.tag` | `otel/opentelemetry-collector-k8s`, `""` | Collector image. The default tag is the chart `appVersion`. |
| `featureGates` | `""` | Comma-separated collector feature gates. |
| `selfTelemetry.endpoint` | `""` | OTLP gRPC endpoint for the spans and metrics of the collectors. |
| `selfTelemetry.tracesSampleRatio` | `0.01` | Sample ratio of the collector spans. |
| `droppedResourceAttributes` | see values.yaml | Resource attributes to drop from every signal. |
| `resourceAttributes` | `{}` | Static resource attributes for every signal. |
| `targetAllocator.scrapeInterval` | `30s` | Scrape interval. |
| `collectors.<collector>.enabled` | `true` | Run the `node`, `nodeScraper`, `cluster`, or `events` collector. |
| `collectors.<collector>.configOverrides` | `{}` | Config to merge on top of the collector config. A list replaces the list in the config. |
| `collectors.node.traces.noisyUrlPatterns` | see values.yaml | URL patterns of the GET spans to drop. |
| `collectors.node.fileStorage.maxSize`, `collectors.nodeScraper.fileStorage.maxSize` | `1073741824` | Maximum size of each storage file on the node, in bytes. |
| `collectors.nodeScraper.logs.enabled`, `kubelet.enabled`, `cadvisor.enabled`, `targetAllocator.enabled` | `true` | Collect the container logs, the kubelet metrics, the cAdvisor metrics, or the monitor targets. |
| `collectors.cluster.targetAllocator.enabled` | `true` | Scrape the targets of monitors with the cluster collector label. |
| `collectors.cluster.targetAllocator.allowNamespaces` | `[]` | More namespaces with monitors for the cluster collector. |
| `collectors.cluster.scrapes.apiserver.enabled` | `true` | Scrape the kube-apiserver. |
| `collectors.cluster.scrapes.apiserver.metricAllowlist` | `""` | Regex of the kube-apiserver metrics to keep. |
| `collectors.events.storage.size`, `className` | `1Gi`, `""` | Volume of the events collector. |
| `aws.enabled` | `false` | Add the EKS metadata. |
| `aws.roleArn` | `""` | IAM role of the collectors (IRSA). |
| `aws.fargate.enabled` | `false` | Support Fargate nodes. |
| `aws.cloudwatch.enabled` | `false` | Run the cloudwatch collector. |
| `aws.cloudwatch.roleArn` | `""` | IAM role of the cloudwatch collector (IRSA). |
| `aws.cloudwatch.region`, `pollInterval`, `logsDelay` | `""`, `1m`, `60s` | Region, poll interval, and delay of the log polls. |
| `aws.cloudwatch.sources` | see values.yaml | The EKS control plane, Fargate, and CloudFront log groups. |
| `aws.cloudwatch.logGroups` | `{}` | More log groups. |
| `aws.cloudwatch.storage.size`, `className` | `1Gi`, `""` | Volume of the cloudwatch collector. |
| `azure.enabled` | `false` | Add the AKS and Azure metadata. |
| `azure.eventhub.enabled` | `false` | Run the eventhub collector. Also needs `azure.enabled`. |
| `azure.eventhub.clientId` | `""` | Client ID of the managed identity of the eventhub collector. Required with `azure.eventhub.enabled`. |
| `azure.eventhub.hubs` | `{}` | Event hubs to read, each with the host name of its `namespace` and its `name`. Required with `azure.eventhub.enabled`. |
| `azure.eventhub.autoscaling.keda.enabled`, `minReplicas`, `maxReplicas`, `targetCPUUtilizationPercentage` | `false`, `2`, `16`, `70` | Scale the eventhub collector on its CPU usage. |
| `kubeStateMetrics.enabled` | `false` | Install kube-state-metrics, with values under `kube-state-metrics`. |
| `nodeExporter.enabled` | `false` | Install prometheus-node-exporter, with values under `prometheus-node-exporter`. |
| `ciliumNetworkPolicy.enabled` | `false` | Restrict the traffic of the collectors with Cilium policies. |
| `networkPolicy.enabled` | `false` | Restrict the traffic of the collectors with Kubernetes NetworkPolicies. |
| `alloy.profileReceiver.enabled` | `false` | Run the profile receiver. |
| `alloy.profileReceiver.port` | `4040` | Port for the Pyroscope SDKs. |
| `alloy.profiler.enabled` | `false` | Run the profiler. |
| `alloy.pyroscope.endpoint` | `""` | URL of Pyroscope. Required for the Alloy DaemonSets. |
| `alloy.pyroscope.tenant`, `insecureSkipVerify`, `basicAuth` | see values.yaml | Tenant, TLS, and basic auth for Pyroscope. |
| `alloy.externalLabels` | `{}` | Static labels for every profile. |
| `alloy.nodeAffinity` | `[]` | Node affinity of the Alloy DaemonSets. |
| `alloy.image.repository`, `alloy.image.tag` | see values.yaml | Alloy image. |
