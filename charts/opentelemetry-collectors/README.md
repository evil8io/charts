# opentelemetry-collectors

Four [OpenTelemetry Collectors](https://opentelemetry.io/docs/collector/) for a Kubernetes cluster: node, cluster, events, and cloudwatch. Each collector sends its signals as OTLP/HTTP to `exporter.endpoint`.

The chart also contains two [Grafana Alloy](https://grafana.com/docs/alloy/) DaemonSets for profiles, the profile receiver and the profiler. The pods of both DaemonSets send the profiles to Pyroscope.

## Collectors

| Collector | Workload | Collects |
|---|---|---|
| node | DaemonSet | OTLP, OTel Arrow, container logs, kubelet and cAdvisor metrics of its node |
| cluster | StatefulSet | Targets with the target allocator labels, the kube-apiserver, the Fargate kubelets |
| events | StatefulSet, 1 replica | Kubernetes events |
| cloudwatch | StatefulSet, 1 replica | CloudWatch log groups |

The node, cluster, and events collectors are on by default. To turn off one of these collectors, set `collectors.<collector>.enabled` to false. To turn on the cloudwatch collector, set `aws.enabled` and `aws.cloudwatch.enabled` to true.

The node collector receives OTLP on port 4317 (gRPC and OTel Arrow) and port 4318 (HTTP) of the Service `<fullname>-node-collector`. It accepts profiles on port 4318 only. It also scrapes the targets of each ServiceMonitor, PodMonitor, Probe, and ScrapeConfig object that does not have the labels of `collectors.cluster.targetAllocator.matchLabels`. To turn off one source of the node collector, set its key to false:

- `collectors.node.logs.enabled`: the container logs.
- `collectors.node.kubelet.enabled`: the kubelet metrics.
- `collectors.node.cadvisor.enabled`: the cAdvisor metrics.
- `collectors.node.targetAllocator.enabled`: the targets of the ServiceMonitor, PodMonitor, Probe, and ScrapeConfig objects.

The cluster collector scrapes the targets of each ServiceMonitor, PodMonitor, Probe, and ScrapeConfig object that has the labels of `collectors.cluster.targetAllocator.matchLabels`. It reads these objects only in the release namespace and in the namespaces of `collectors.cluster.targetAllocator.allowNamespaces`. The default label is `target: opentelemetry-cluster-collector`. To turn off these scrapes, set `collectors.cluster.targetAllocator.enabled` to false.

The collectors do not scrape a ServiceMonitor endpoint that has `bearerTokenFile`, or that has `caFile`, `certFile`, or `keyFile` in `tlsConfig`. A collector reads such a file from its own pod. A user who can create a ServiceMonitor could thus read a file of the collector, for example its ServiceAccount token. The collectors scrape the other endpoints of the monitor.

To turn off the kube-apiserver scrape of the cluster collector, set `collectors.cluster.scrapes.apiserver.enabled` to false.

The events collector sends the Kubernetes events as logs with the service name `kubernetes-events`.

To change the config of a collector, set `collectors.<collector>.configOverrides`, or `aws.cloudwatch.configOverrides` for the cloudwatch collector. Helm deep-merges this value on top of the collector config. A list in the value replaces the list in the config.

```yaml
collectors:
  cluster:
    configOverrides:
      exporters:
        otlp_http:
          timeout: 30s
```

## Profiles

The profile receiver and the profiler derive these labels from the pod and add them to every profile: `k8s.namespace.name`, `service.namespace`, `service.name`, `service_name`, and `service.version`. The labels also contain the name of the Deployment, StatefulSet, DaemonSet, Job, or CronJob of the pod, as `k8s.<kind>.name`. A pulled profile and an eBPF profile also have `k8s.container.name`, but a pushed profile does not. The node collector derives the same names and values for the other signals of the pod. The profile receiver and the profiler use the value of the pod annotation `resource.opentelemetry.io/service.name`, `service.namespace`, or `service.version` in place of the derived value. For a pushed profile, the receiver reads `service.version` only from that annotation or from the pod label `app.kubernetes.io/version`, not from an image tag.

The priority class of both DaemonSets is `system-node-critical`. On a full node, the scheduler evicts a pod with a lower priority for them. To keep the DaemonSets off a node pool, set `alloy.nodeAffinity`.

### Profile receiver

Set `alloy.profileReceiver.enabled` to true to run the profile receiver. It does not need privileges.

To pull the profiles of a pod, add the annotations `profiles.grafana.com/<type>.<field>` to the pod. The types are `memory`, `cpu`, `goroutine`, `block`, `mutex`, and `fgprof`. The fields are:

- `scrape`: set it to `"true"` to pull the type. The pod must also have `port_name` or `port`.
- `port_name`: the name of the container port of the endpoint.
- `port`: the number of the port of the endpoint.
- `path`: the path of the endpoint.
- `scheme`: `http` or `https`.
- `container`: the name of the container that serves the endpoint.

A pod with more than one container needs `container` when it has `port`, because the receiver otherwise pulls the endpoint one time for each container. An init container is never a target.

The receiver pulls a `cpu` or `fgprof` profile every 30 seconds. Each such profile contains the samples of 10 seconds.

To push profiles, send the profiles of a Pyroscope SDK to the Service `alloy-profile-receiver` on port `alloy.profileReceiver.port`. Kubernetes routes each push to the receiver on the node of the pod. A pod on a node without the receiver cannot push.

Each pushed profile must have the label `alloy.profileReceiver.podAddressLabel`, with the IP address of the pod as its value. The receiver replaces the other labels of the SDK, also the application name, with the labels that it derives from the pod. The receiver drops these profiles:

- a profile without the address label,
- a profile with an address that is not a pod on the node of the receiver,
- a profile of a pod in the host network.

The SDK gets HTTP 200 also for a dropped profile. The receiver does not verify the address label. Thus a client that can reach the receiver can send a profile with the address of another pod of the node.

### Profiler

Set `alloy.profiler.enabled` to true to run the profiler. By default, it has these privileges:

- It runs in the host PID namespace (`hostPID: true`).
- It runs as root, with a read-only root filesystem and without `privileged`.
- It has the capabilities `BPF`, `PERFMON`, `SYS_PTRACE`, `SYS_RESOURCE`, `DAC_READ_SEARCH`, `SYSLOG`, and `CHECKPOINT_RESTORE`.
- Its seccomp profile, its AppArmor profile, and its SELinux type are unconfined (`spc_t`).
- It mounts the host directory `/sys/kernel/tracing` read-only.

These settings must be allowed in the namespace of the release.

The profiler records eBPF CPU profiles of a pod only when the pod has the annotation `profiles.grafana.com/cpu.ebpf.enabled: "true"`. The eBPF profile of a Java process has the Java method names.

## Platforms

Set `aws.enabled` to true to add the `eks` resource detector to the node, cluster, and events collectors. The detector reads the cloud account ID, the cloud region, and the cluster name.

Set `aws.roleArn` to the ARN of an IAM role for the node, cluster, and events collectors. The collectors use the role through IAM roles for service accounts (IRSA). The `eks` detector calls `ec2:DescribeInstances` with this role.

Set `aws.fargate.enabled` to true to keep the collectors and the Alloy DaemonSets off the Fargate nodes. The cluster collector then scrapes the kubelet and the cAdvisor of the Fargate nodes.

Set `azure.enabled` to true to add the `aks` and `azure` resource detectors to the node, cluster, and events collectors. The detectors read the subscription ID and the cloud region. On the node collector, they also read the zone and the attributes of the VM. The detectors read the instance metadata service, so the pods of these collectors need network access to `169.254.169.254`.

On a platform without a resource detector, set `resourceAttributes` to static resource attributes. The node, cluster, and events collectors add these attributes to every signal.

## Subcharts

Set `kubeStateMetrics.enabled` to true to install kube-state-metrics. Put its values under the `kube-state-metrics` key. The cluster collector scrapes kube-state-metrics.

Set `nodeExporter.enabled` to true to install prometheus-node-exporter. Put its values under the `prometheus-node-exporter` key.

## Prerequisites

- The [opentelemetry-operator](https://github.com/open-telemetry/opentelemetry-operator), for the `OpenTelemetryCollector` CRD.
- The Prometheus Operator CRDs (`ServiceMonitor`, `PodMonitor`, `Probe`, `ScrapeConfig`), for the target allocators of the node and cluster collectors.
- [Cilium](https://cilium.io/) and a cluster-wide Cilium policy that allows DNS, when `ciliumNetworkPolicy.enabled` is true.
- A Pyroscope endpoint, when `alloy.profileReceiver.enabled` or `alloy.profiler.enabled` is true.

## Network Policies

When `ciliumNetworkPolicy.enabled` is true, Helm creates a CiliumNetworkPolicy with these rules:

- The node, cluster, and events collectors can connect to any destination.
- The node collector accepts connections from any source.
- The cloudwatch collector can connect only to these destinations:
  - the kube-apiserver
  - TCP port 443
  - the TCP port of `exporter.endpoint`
  - the node collector on port 4317
- The profile receiver accepts connections on `alloy.profileReceiver.port` only from the pods and the nodes of the cluster. It can connect to any destination.
- The profiler can connect to any destination.
- The profile receiver and the profiler cannot connect to the instance metadata addresses `169.254.169.254` and `fd00:ec2::254`.

For a cluster without Cilium, set `networkPolicy.enabled` to true. Helm then creates NetworkPolicy objects with the same rules. These are the differences:

- The profile receiver and the profiler can connect to the instance metadata addresses.
- The profile receiver accepts connections from the pods of the cluster only.
- In place of the kube-apiserver, the cloudwatch collector can connect to TCP port 6443 and to port 53 (DNS) on any destination.

## Values

| Key | Default | Description |
|---|---|---|
| `clusterName` | `""` (required) | Name of the cluster, in the `k8s.cluster.name` resource attribute of every signal. |
| `image.repository`, `image.tag` | `otel/opentelemetry-collector-k8s`, `""` | Image of the node, cluster, and events collectors. With an empty tag, Helm uses the chart `appVersion`. |
| `featureGates` | `""` | Comma-separated feature gates for every collector. |
| `exporter.endpoint` | `""` (required) | OTLP/HTTP endpoint of the backend, for example an OpenTelemetry gateway. |
| `exporter.tenant` | `""` | Value of the `X-Scope-OrgID` header. With an empty value, the collectors do not send the header. |
| `exporter.insecureSkipVerify` | `false` | When it is true, the collectors do not verify the TLS certificate of the endpoint. |
| `exporter.basicAuth.username`, `password` | `""` | Basic auth for the endpoint. With an empty username, the collectors do not use basic auth. |
| `selfTelemetry.endpoint` | `""` | OTLP gRPC endpoint (`host:port`) for the spans and metrics of the collectors. When it is set, the node collector sends them to itself instead. With an empty value, the collectors do not export them. |
| `selfTelemetry.tracesSampleRatio` | `0.01` | Sample ratio for the root spans of the collectors. |
| `targetAllocator.scrapeInterval` | `30s` | Scrape interval of the target allocators and of the kubelet, cAdvisor, and kube-apiserver jobs. |
| `aws.fargate.nodeSelector` | `eks.amazonaws.com/compute-type: fargate` | The node label that identifies a Fargate node. |
| `aws.cloudwatch.roleArn` | `""` | IAM role for the cloudwatch collector (IRSA). The collector calls `logs:FilterLogEvents` with this role. For a `logGroups` entry with a prefix or a pattern, it also calls `logs:DescribeLogGroups`. |
| `aws.cloudwatch.region`, `pollInterval` | `""`, `1m` | AWS region of the log groups, except the CloudFront log group. Poll interval of every log group. |
| `aws.cloudwatch.logsDelay` | `60s` | Time between the end of each poll window and now. |
| `aws.cloudwatch.storage.size`, `className` | `1Gi`, `""` | PersistentVolumeClaim for the receiver checkpoints and the exporter queue. |
| `aws.cloudwatch.fileStorage.maxSize` | `268435456` | Maximum size of each storage file in the PersistentVolumeClaim, in bytes. Keep it at a quarter of `storage.size`, because the collector writes a second copy of a file during compaction. |
| `aws.cloudwatch.sources.controlPlane` | `enabled: true` | The control plane log group of an EKS cluster. Set `logGroup` to its name, `/aws/eks/<cluster>/cluster`. |
| `aws.cloudwatch.sources.fargate` | `enabled: true` | The Fargate pod log group. Set `logGroup` to its name, `/aws/eks/<cluster>/fargate`. |
| `aws.cloudwatch.sources.cloudfront` | `enabled: false`, `region: us-east-1` | A CloudFront standard log group. Set `logGroup` to its name. |
| `aws.cloudwatch.sources.cloudfront.geoip` | `enabled: false` | Client geolocation attributes from the GeoLite2-City database. An init container downloads the database from the URL prefix in `mirror`. `mirror` is required. |
| `aws.cloudwatch.logGroups` | `{}` | Other log groups, one entry per key. See `values.yaml` for the entry shape. |
| `alloy.image.repository`, `alloy.image.tag` | `grafana/alloy`, `v1.22.0` | Image of the two Alloy DaemonSets. |
| `alloy.pyroscope.endpoint` | `""` (required when `alloy.profileReceiver.enabled` or `alloy.profiler.enabled` is true) | URL of Pyroscope, for example `https://pyroscope.example.com`. |
| `alloy.pyroscope.tenant` | `""` | Value of the `X-Scope-OrgID` header. With an empty value, the profile receiver and the profiler do not send the header. |
| `alloy.pyroscope.insecureSkipVerify` | `false` | When it is true, the profile receiver and the profiler do not verify the TLS certificate of Pyroscope. |
| `alloy.pyroscope.basicAuth.username`, `password` | `""` | Basic auth for Pyroscope. With an empty username, the profile receiver and the profiler do not use basic auth. |
| `alloy.externalLabels` | `{}` | Static labels of every profile, next to `k8s.cluster.name`. A name starts with a letter or `_` and contains only letters, digits, `_`, and `.`. |
| `alloy.resourceAnnotations` | `[deployment.environment, deployment.environment.name]` | Keys of the pod annotations `resource.opentelemetry.io/<key>` that become a label of a profile. Without the annotation of `deployment.environment.name`, the label `deployment.environment.name` has the value of the annotation of the old key `deployment.environment`. Each key starts with a letter or `_` and contains only letters, digits, `_`, and `.`. |
| `alloy.nodeAffinity` | `[]` | Node selector requirements of the two DaemonSets, for example to keep the pods off a dedicated node pool. |
| `alloy.profileReceiver.enabled` | `false` | When it is true, Helm installs the profile receiver. |
| `alloy.profileReceiver.port` | `4040` | Port of the Service and of the pods for the Pyroscope SDKs. |
| `alloy.profileReceiver.podAddressLabel` | `k8s.pod.ip` | Label of a pushed profile that contains the IP address of its pod. A name starts with a letter or `_` and contains only letters, digits, `_`, and `.`. |
| `alloy.profiler.enabled` | `false` | When it is true, Helm installs the profiler. |
| `collectors.node.traces.noisyUrlAttributes` | see values.yaml | Span attributes that the node collector compares with `collectors.node.traces.noisyUrlPatterns`. |
| `collectors.node.traces.noisyUrlPatterns` | see values.yaml | RE2 regular expressions. The node collector drops a GET span when one of its URL attributes matches a pattern. Examples are the spans of health checks and static files. |
| `collectors.node.fileStorage.maxSize` | `1073741824` | Maximum size of each storage file on the root volume of the node, in bytes. |
| `collectors.cluster.scrapes.apiserver.metricAllowlist` | `""` | A regex of the kube-apiserver metric names that the cluster collector keeps. With an empty value, the collector keeps every metric. |
| `collectors.cluster.targetAllocator.allowNamespaces` | `[]` | Other namespaces with ServiceMonitor, PodMonitor, Probe, and ScrapeConfig objects for the cluster collector. The release namespace is always included. |
| `collectors.events.storage.size`, `className` | `1Gi`, `""` | PersistentVolumeClaim for the checkpoint of the event watch and the exporter queue. |
