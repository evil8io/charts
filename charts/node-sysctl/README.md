# node-sysctl

Sets kernel parameters (sysctls) on each selected node. Use it for nodes whose boot
configuration you cannot change, for example the nodes of a managed node pool.

```yaml
sysctls:
  - name: fs.inotify.max_user_instances
    value: "8192"
  - name: net.ipv4.tcp_rmem
    value: "4096 87380 33554432"
```

Put each value in quotes.

- The values stay after a restart of the node.
- After you remove an entry or uninstall the chart, the nodes keep the value. Replace the
  nodes to get the kernel default again.
- A `net.*` value applies to the network namespace of the node. A pod with its own network
  namespace can have another value.

## Requirements

- The nodes use systemd.
- `/etc/sysctl.d` on the nodes is writable.
- A privileged pod with `hostPID` and `hostNetwork` must be permitted in the namespace of
  the Helm release.

## Startup taint

Kubernetes can start other pods on a new node before the values are set. To prevent this,
give the nodes the taint `taintRemover.taint` as a startup taint and set
`taintRemover.enabled` to `true`.

## Values

| Key | Default | Description |
|---|---|---|
| `sysctls` | none, required | The kernel parameters, each with a `name` and a `value`. |
| `image.repository` | `dtzar/helm-kubectl` | The image of all containers. The image needs `nsenter`, `sh`, and `sleep`. For the taint remover, the image also needs `seq`, `jq`, and `kubectl`. |
| `nodeSelector` | `kubernetes.io/os: linux` | The node selector of the pods. |
| `affinity` | `{}` | The affinity of the pods. |
| `tolerations` | a toleration for each taint | The tolerations of the pods. Keep a toleration for `taintRemover.taint`. |
| `resources` | 10m CPU, 16Mi memory | The resources of the containers `sysctl` and `pause`. |
| `priorityClassName` | `system-node-critical` | The priority class of the pods. |
| `updateStrategy` | `type: RollingUpdate` | The update strategy of the DaemonSet. With `OnDelete`, a node gets a change only after its pod is deleted. |
| `taintRemover.enabled` | `false` | Removes the startup taint from the node after the values are set. |
| `taintRemover.taint` | `startup-taint.cluster-autoscaler.kubernetes.io/sysctl-not-ready` | The key of the startup taint. |
| `labels` | `{}` | Extra labels on the DaemonSet and the ServiceAccount. |
| `annotations` | `{}` | Extra annotations on the DaemonSet. |
| `podLabels` | `{}` | Extra labels on the pods. |
| `podAnnotations` | `{}` | Extra annotations on the pods. |
