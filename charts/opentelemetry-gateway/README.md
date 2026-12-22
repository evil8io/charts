# opentelemetry-gateway

With this chart, the [opentelemetry-operator](https://github.com/open-telemetry/opentelemetry-operator) manages four [OpenTelemetry Collectors](https://opentelemetry.io/docs/collector/), one for each signal. The collectors receive OTLP and OTel Arrow and send the signals to Loki, Tempo, Mimir, and Pyroscope.

## Collectors

For the release name `otel-gateway`, the Service of a collector is `otel-gateway-<signal>-collector`. The signals are `logs`, `traces`, `metrics`, and `profiles`. Each collector accepts every signal, on these ports:

| Port | Protocol |
|---|---|
| 4317 | OTLP gRPC and OTel Arrow, without profiles |
| 4318 | OTLP/HTTP |
| 4319 | OTLP gRPC, for profiles |
| 3500 | Loki push API |

The collectors send the tenant of each request, from its `x-scope-orgid` header, to Loki, Mimir, and Pyroscope. The collectors send the `defaultTenant` value to Tempo as the tenant of every request.

The logs collector replaces secrets with a known format in log messages with `[REDACTED:<type>]`, for example a GitHub token, a JWT, or the password in a URL.

The collectors drop a GET span when one of its URL attributes matches a pattern in `noisyUrlPatterns`. Examples are the spans of health checks and static files. The collectors also derive RED metrics (rate, errors, and duration) from the spans and send them to Mimir. To turn off these span metrics, set `spanMetrics.enabled` to false. Each collector pod limits the number of combinations of span name and attributes per service. Above the limit, it counts the other spans of the service in one series with the attribute `otel.metric.overflow`.

To change the collector config, set `configOverrides`. Helm deep-merges `configOverrides` into the collector config. Helm replaces a list in the config as a whole with the list in `configOverrides`.

```yaml
configOverrides:
  exporters:
    otlp_http/tempo:
      endpoint: http://tempo-distributor.tempo:4318
```

## Prerequisites

- The opentelemetry-operator, for the `OpenTelemetryCollector` CRD.
- [KEDA](https://keda.sh/), which scales each collector. To run without KEDA, set `autoscaling.keda.enabled` to false.
- The Gateway API CRDs and a Gateway, when `httpRoute.enabled` or `grpcRoute.enabled` is true.
- [Cilium](https://cilium.io/) and a cluster-wide Cilium policy that allows DNS, when `ciliumNetworkPolicy.enabled` is true.

## Helm timeout

Set the Helm timeout above the time of the slowest collector rollout, because Helm waits for the rollouts.

## Network Policies

To limit the traffic of the collectors, set `ciliumNetworkPolicy.enabled` to true. In a cluster without Cilium, set `networkPolicy.enabled` to true. The policy also limits the egress of every other pod in the namespace, so install the chart in its own namespace. With one of these values, also set the peers of the collectors:

- `networkPolicyPeers.ingressNamespaces`: the namespaces of the pods that connect to the collectors. With an empty list, the collectors accept connections from every source.
- `networkPolicyPeers.distributorNamespaces`: the namespaces of the backends. The pods of a backend need the label `app.kubernetes.io/component: distributor`. With an empty list, the collectors cannot connect to a backend. The exception is a backend on port 443 or 6443 in a cluster without Cilium.
- `networkPolicyPeers.selfTelemetry.namespace` and `networkPolicyPeers.selfTelemetry.podLabels`: the namespace and the labels of the pods behind `selfTelemetry.endpoint`. The collectors can connect to port 4317 of these pods.

## Values

| Key | Default | Description |
|---|---|---|
| `featureGates` | `""` | More collector feature gates, comma-separated. Helm always adds `service.profilesSupport`. |
| `replicaCount` | `3` | Replicas of each collector when `autoscaling.keda.enabled` is false. |
| `autoscaling.keda.minReplicas`, `maxReplicas` | `3`, `90` | Replica bounds of each collector. |
| `autoscaling.keda.targetCPUUtilizationPercentage` | `50` | CPU target, in percent of the CPU request. |
| `autoscaling.keda.targetMemoryUtilizationPercentage` | `50` | Memory target, in percent of the memory request. |
| `defaultTenant` | `anonymous` | Tenant for a request without an `x-scope-orgid` header. |
| `endpoints.logs`, `traces`, `metrics`, `profiles` | distributor Services in the release namespace | OTLP/HTTP endpoints of the backends. |
| `selfTelemetry.endpoint` | `""` | OTLP gRPC endpoint (`host:port`) for the spans and metrics of the collectors. When the value is empty, the collectors do not export them. |
| `selfTelemetry.tracesSampleRatio` | `0.01` | Sample ratio for the root spans of the collectors. |
| `indexedLabels` | see values.yaml | Resource attributes that Loki indexes as labels. The collectors move these keys from the log records to the resource. They remove every other resource attribute from a profile, except the keys of `profileLabels`. They also remove `host.name` from a profile that has `k8s.pod.name`. |
| `profileLabels` | `[service.version]` | More resource attributes that the collectors keep on a profile. |
| `droppedResourceAttributes` | see values.yaml | Resource attributes that the collectors delete from the traces, metrics, and logs. |
| `noisyUrlAttributes` | see values.yaml | Span attributes that the collectors compare with `noisyUrlPatterns`. |
| `noisyUrlPatterns` | see values.yaml | RE2 regular expressions. |
| `spanMetrics.extraDimensions` | `[]` | Attribute keys that the collectors add as span metric dimensions, next to the built-in list. |
| `grafanaCloudMetrics.enabled` | `false` | When true, the collectors derive Grafana Cloud host metrics from the spans. |
| `httpRoute.enabled`, `hostnames`, `parentRefs` | off | HTTPRoute for OTLP/HTTP. |
| `grpcRoute.enabled`, `hostnames`, `parentRefs` | off | GRPCRoute for OTLP gRPC and OTel Arrow. |
| `readinessHook.image.repository`, `tag` | `dtzar/helm-kubectl`, see values.yaml | The image needs `kubectl` 1.31 or later. |
| `readinessHook.timeout` | `4m` | Timeout of each `kubectl` call of the readiness hook. |
