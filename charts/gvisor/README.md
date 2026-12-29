# gvisor

Installs [gVisor](https://gvisor.dev) on each selected node. Use the chart for nodes whose
image or boot script does not contain gVisor.

## Requirements

- The nodes run Linux 5.6 or later on x86_64 or arm64.
- systemd runs containerd as the unit `containerd`.
- The file `containerd.configPath` contains the table of the runtime `runc`, for example
  `[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc]`.
- The nodes have `bash`, `curl`, `tar`, `zstd`, and `sha512sum`.
- The nodes have egress to `storage.googleapis.com` on port 443.
- A privileged pod with `hostPID` and `hostNetwork` must be permitted in the namespace of
  the Helm release.

## RuntimeClass

The chart does not contain a RuntimeClass. Create a RuntimeClass with the handler `runsc`.
A pod that has the name of this RuntimeClass in `runtimeClassName` then runs in gVisor.
When only some nodes have gVisor, give the RuntimeClass the node selector of those nodes:

```yaml
apiVersion: node.k8s.io/v1
kind: RuntimeClass
metadata:
  name: gvisor
handler: runsc
scheduling:
  nodeSelector:
    example.com/runtime: gvisor
```

## Startup taint

The scheduler can place a pod on a new node before the install is complete. A pod with
the RuntimeClass does not start on such a node. To prevent this, give each selected node
the taint `taintRemover.taint` as a startup taint. Then set `taintRemover.enabled` to
`true`.

## gVisor upgrade

After an upgrade of the Helm release, the old gVisor version stays on a node with gVisor.
To get a new `gvisor.version` on a node, replace the node.

## Values

| Key | Default | Description |
|---|---|---|
| `gvisor.version` | none, required | The gVisor release, for example `"20261116.0"`. Write the value in quotes. Without quotes, the YAML parser reads the value as a number. Helm then rejects the value. |
| `containerd.configPath` | `/etc/containerd/config.toml` | The containerd configuration file on the node. |
| `image.repository` | `dtzar/helm-kubectl` | The image of all containers. The image needs `nsenter` and `sleep`. For the taint remover, the image also needs `sh`, `seq`, `jq`, and `kubectl`. |
| `nodeSelector` | `kubernetes.io/os: linux` | The node selector of the pods. |
| `affinity` | `{}` | The affinity of the pods. |
| `tolerations` | a toleration for each taint | The tolerations of the pods. Helm replaces the list as a whole. When you set the list, keep a toleration for `taintRemover.taint`. Without it, Kubernetes does not schedule the pod on a new node. The startup taint then stays on the node. |
| `resources` | 100m CPU, 256Mi memory | The resources of the install container. Keep the memory limit above 128Mi. With a limit of 128Mi, the kernel kills `tar` at the extraction of the gVisor archive. |
| `labels` | `{}` | Extra labels on the DaemonSet and the ServiceAccount. |
| `taintRemover.enabled` | `false` | Removes the startup taint from the node after the install. |
| `taintRemover.taint` | `startup-taint.cluster-autoscaler.kubernetes.io/gvisor-not-ready` | The key of the startup taint. |
