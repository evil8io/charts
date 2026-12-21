# node-local-dns

NodeLocal DNSCache (node-cache) for a cluster with Cilium. A cache pod on each Linux node
answers the DNS queries of the pods on that node.

Install the chart in the namespace of the cluster DNS Service.

On AKS, do not set the labels `kubernetes.io/cluster-service` and `addonmanager.kubernetes.io/mode` in `labels`, because there an object with these labels is deleted.

## Cilium local redirect mode

The chart is for Cilium [local redirect mode](https://docs.cilium.io/en/stable/network/kubernetes/local-redirect-policy/) only. Set the Cilium Helm value `localRedirectPolicies.enabled` to `true`. On a running Cilium, restart the Cilium operator and the Cilium agents after the change.

Apply a CiliumLocalRedirectPolicy and a CiliumNetworkPolicy after Cilium, after the
CoreDNS release, and after this release. These examples are for CoreDNS from the coredns
chart in the namespace `kube-system`:

```yaml
apiVersion: cilium.io/v2
kind: CiliumLocalRedirectPolicy
metadata:
  name: node-local-dns
  namespace: kube-system
spec:
  redirectFrontend:
    serviceMatcher:
      serviceName: kube-dns
      namespace: kube-system
  redirectBackend:
    localEndpointSelector:
      matchLabels:
        app.kubernetes.io/name: node-local-dns
    toPorts:
      - port: "53"
        name: dns
        protocol: UDP
      - port: "53"
        name: dns-tcp
        protocol: TCP
---
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: dns
  namespace: kube-system
specs:
  - description: Allow DNS queries from the cluster to node-local-dns, and egress from node-local-dns to kube-apiserver and to port 53 of CoreDNS
    endpointSelector:
      matchLabels:
        app.kubernetes.io/name: node-local-dns
    ingress:
      - fromEntities:
          - cluster
        toPorts:
          - ports:
              - port: "53"
    egress:
      - toEntities:
          - kube-apiserver
      - toEndpoints:
          - matchLabels:
              app.kubernetes.io/name: coredns
        toPorts:
          - ports:
              - port: "53"
  - description: Allow DNS queries from all entities to CoreDNS, and egress from CoreDNS to kube-apiserver and to port 53
    endpointSelector:
      matchLabels:
        app.kubernetes.io/name: coredns
    ingress:
      - fromEntities:
          # The entity all includes Fargate nodes.
          - all
        toPorts:
          - ports:
              - port: "53"
    egress:
      - toEntities:
          - kube-apiserver
      - toPorts:
          - ports:
              - port: "53"
```

## Taint remover and role label

To keep other pods off a new node until the cache answers, give the node the taint
`taintRemover.taint` as a startup taint. Then set `taintRemover.enabled` to `true`. The
taint is also removed after 120 failed queries.

With `nodeRoleLabel.enabled`, the cache pod sets the label
`node-role.kubernetes.io/<value>` on its node. `<value>` is the value of the node label in
`nodeRoleLabel.key`.

## Values

| Key | Default | Description |
|---|---|---|
| `affinity` | a node affinity for Linux nodes with the architecture `amd64` or `arm64` | The affinity of the cache pods. Helm replaces a list as a whole, so repeat the default expressions when you add an expression. On EKS with Fargate nodes, add `eks.amazonaws.com/compute-type NotIn fargate`, because EKS Fargate does not run DaemonSet pods. |
| `nodeSelector` | `kubernetes.io/os: linux` | The node selector of the cache pods. |
| `labels` | `{}` | Extra labels on the DaemonSet, the ConfigMap, the ServiceAccount, and the upstream Service. |
| `extraArgs` | `-skipteardown=true`, `-setupiptables=false`, `-setupinterface=false` | Extra node-cache flags. Keep the three default flags when you set `extraArgs`, because local redirect mode needs them. The container arguments already contain `-localip`, `-conf`, and `-upstreamsvc`. |
| `upstreamService.name` | `kube-dns-upstream` | The name of the Service in front of the upstream DNS server. |
| `upstreamService.selector` | `app.kubernetes.io/name: coredns` | The pod labels of the upstream DNS server. For the CoreDNS that AKS manages, set the value to `{app.kubernetes.io/name: null, k8s-app: kube-dns}`. |
| `corefile` | a cache for `cluster.local`, `in-addr.arpa`, `ip6.arpa`, and `.`, with a forward to the upstream Service | node-cache replaces `__PILLAR__CLUSTER__DNS__` with the address of the upstream Service. |
| `terminationGracePeriodSeconds` | `125` | Keep the value above the `lameduck` time of the `health` plugin in `corefile` (120 s). |
| `updateStrategy` | `type: OnDelete` | With the default, the DaemonSet controller does not replace the running cache pods at an upgrade. Delete a cache pod to replace it with a pod of the new spec. |
| `kubectl.image.repository` | `dtzar/helm-kubectl` | The image for the taint remover and the role label. The image needs `kubectl`, `jq`, `getent`, and `timeout`. |
| `nodeRoleLabel.key` | `node.evil8.io/role` | The node label that contains the role name. |
| `taintRemover.taint` | `startup-taint.cluster-autoscaler.kubernetes.io/dns-not-ready` | The key of the startup taint. |
| `podMonitor.enabled` | `false` | With `true`, Helm installs a PodMonitor for the metrics port 9253. With the example CiliumNetworkPolicy, also allow traffic from the scraper to port 9253 of the cache pods. |
