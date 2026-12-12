# drover-policies

Multi-tenancy policies and roles for [drover](https://github.com/evil8io/drover). Install
the chart in the Rancher management cluster and in each downstream cluster. The chart needs
Kyverno 1.19+ and Kubernetes 1.30+.

For the hostname policies, Kyverno reads the Gateway API kinds HTTPRoute, GRPCRoute,
TLSRoute, and ListenerSet in version `v1`. When the cluster does not serve one of these
kinds, set `globalContextEntries.<name>.enabled` to `false` for it, for example
`globalContextEntries.tlsroutes.enabled: false`. Otherwise, Kyverno cannot load the entry.
It then denies each route with a Gateway parent, or each ListenerSet, in the namespaces of
the tenants.

## Policies

| Policy | Kind | Rule |
|---|---|---|
| `drover.namespace-project-assign`, `drover.namespace-project-required` | MutatingPolicy, ValidatingPolicy | Kyverno adds a new namespace of a tenant to the Rancher project of the tenant. When the tenant has more than one project, Kyverno denies the request. The deny message contains the projects to choose from. While the cluster role bindings are not loaded, Kyverno denies a new namespace without a project, except for a cluster administrator. |
| `drover.namespace-quotas.<revision>` | GeneratingPolicy | Kyverno generates a ResourceQuota and a LimitRange in every namespace of a tenant. |
| `drover.namespace-synced-metadata-protected` | ValidatingPolicy | A tenant cannot change the labels and the annotations that the drover project sync copies from a project to its namespaces. |
| `drover.namespace-platform-metadata` | MutatingPolicy | Kyverno sets the platform labels and annotations on every platform namespace. |
| `drover.namespace-platform-name-deny` | ValidatingPolicy | A Rancher user or a ServiceAccount outside the platform namespaces cannot create a namespace with a name in `policies.namespace-platform-metadata.namespaces` or with a prefix in `policies.namespace-platform-name-deny.deniedPrefixes`. |
| `drover.namespace-project-removal-deny` | ValidatingPolicy | A tenant cannot remove a namespace from its project, or set a project id on it that is not valid for this cluster. |
| `drover.namespace-reserved-labels-protected` | ValidatingAdmissionPolicy | A tenant cannot set, change, or remove a namespace label in `policies.namespace-reserved-labels-protected.keys`. |
| `drover.route-hostname-unique` | ValidatingPolicy | A route of a tenant needs a hostname when the route has a Gateway parent. A tenant cannot use a wildcard hostname or a hostname of another project on such a route. |
| `drover.listenerset-hostname-unique` | ValidatingPolicy | Every listener of a ListenerSet of a tenant must have a hostname. A tenant cannot use a hostname of a ListenerSet of another project. |
| `drover.prometheus-monitor-namespaceselector-scope`, `drover.prometheus-monitor-namespaceselector-scope-existing` | MutatingPolicy | Kyverno sets the namespace selector of a PodMonitor or a ServiceMonitor of a tenant to its own namespace. |
| `drover.generated-objects-protected` | ValidatingAdmissionPolicy | A tenant cannot change or delete an object that Kyverno generated. |
| `drover.managed-metadata-protected` | ValidatingAdmissionPolicy | A tenant cannot set, change, or remove a label or an annotation under `managedPrefix`. |
| `drover.managed-rolebindings-protected` | ValidatingAdmissionPolicy | A tenant cannot change or delete a RoleBinding that the drover project sync created. |
| `drover.project-sync-writes-managed-only` | ValidatingAdmissionPolicy | The drover project sync can write only the objects and the namespace keys that it manages. |
| `drover.reserved-project-accounts-deny` | ValidatingPolicy | Nobody can create or change the drover ServiceAccounts, namespaces, Roles, or bindings of the System project or the Default project. |

## Tenant roles

Tenants get access to the namespaced platform kinds, for example routes, monitors, and
autoscalers, through `tenantRoles`. Each key of `tenantRoles` is a map from API group to
resource plurals. A tenant gets the access of a key through its Rancher project role, in
every namespace of the project:

| Key | Rancher project role | Verbs |
|---|---|---|
| `view` | Read-only | get, list, watch |
| `edit` | Project Member | create, update, patch, delete, deletecollection |
| `admin` | Project Owner | create, update, patch, delete, deletecollection |

### Rancher users

When `rancherUsers.enabled` is `true`, every Rancher user can get, list, and watch
`principals` and `roletemplates`. The Rancher UI reads both when a project owner adds
members to a project. Set the value to `true` in the Rancher management cluster only.

### Public reads

Rancher binds the tenant roles only in the namespaces of a project. A kind in
`tenantRoles` is thus readable only in those namespaces. Set `publicRead` for a kind that
every Rancher user must read outside its project, for example the platform Gateways.
`publicRead` contains two maps:

```yaml
publicRead:
  cluster:
    gateway.networking.k8s.io:
      - gatewayclasses
      - gateways
  namespaces:
    kube-public:
      "":
        - configmaps
```

`cluster` is a map from API group to resource plurals. Every Rancher user can get, list,
and watch every object of a listed kind, cluster-wide. Do not list a kind whose objects
contain names or settings of one tenant, for example PolicyExceptions.

`namespaces` is a map from namespace name to a kind map. A kind map is a map from API
group to resource plurals. Every Rancher user can get, list, and watch the listed kinds in
that namespace only.

## Cluster administrators

On AKS with Azure RBAC, Rancher denies some namespace changes of a cluster administrator.
The administrator cannot create a namespace in a project, move a namespace to another
project, or set a Pod Security label on a namespace. The Azure role of an administrator
does not include the Rancher rights for these changes.

List the RBAC subjects of the cluster administrators in
`rancher.manageNamespacesSubjects`. They can then make these changes in every project:

```yaml
rancher:
  manageNamespacesSubjects:
    - kind: Group
      name: cluster-admins
      apiGroup: rbac.authorization.k8s.io
```

## Values

| Key | Default | Description |
|---|---|---|
| `managedPrefix` | `managed.drover.evil8.io/` | The prefix of the labels and the annotations that drover manages. The value must equal the prefix that drover uses. |
| `kyverno.namespace` | `kyverno` | The namespace of the Kyverno controllers. |
| `rancher.namespace` | `cattle-system` | The namespace of the Rancher Deployment. |
| `rancher.manageNamespacesSubjects` | `[]` | See Cluster administrators. |
| `externalDns.annotationPrefix` | `external-dns.kubernetes.io/` | The prefix of the external-dns annotations that Kyverno reads on a Service for `drover.route-hostname-unique`. |
| `tenantRoles.view`, `tenantRoles.edit`, `tenantRoles.admin` | `{}` | See Tenant roles. |
| `publicRead.cluster`, `publicRead.namespaces` | `{}` | See Public reads. |
| `rancherUsers.enabled` | `false` | See Rancher users. |
| `policies.<name>.enabled` | `true` | Set the value to `false` to turn off the policy `drover.<name>`. |
| `policies.namespace-project-required.nameAnnotation` | `project.display_name` | The key of the namespace annotation with the display name of its project. Kyverno shows the name next to the project id in the deny message. Set the value to `""` to leave the name out. |
| `policies.namespace-quotas.hard` | object counts | The `spec.hard` of the generated ResourceQuota. |
| `policies.namespace-platform-metadata.namespaces` | `[]` | The names of the platform namespaces that have a project, for example the names that Rancher puts in its System project. A namespace without the project annotation is a platform namespace too. |
| `policies.namespace-platform-metadata.labels`, `policies.namespace-platform-metadata.annotations` | `{}` | The labels and the annotations that Kyverno sets on every platform namespace. |
| `policies.namespace-platform-name-deny.deniedPrefixes` | `[]` | The name prefixes that are reserved for platform namespaces, for example `kube-` and `cattle-`. |
| `policies.namespace-reserved-labels-protected.keys` | `[fleet.cattle.io/managed]` | The namespace label keys that only a requester who can patch every namespace can set, change, or remove. List each label that a platform controller acts on. |
| `policies.project-sync-writes-managed-only.bindings` | `[]` | The extra roles of every project ServiceAccount. Set the same list as in `projectSync.serviceAccounts.bindings` of the drover chart. |
| `policies.project-sync-writes-managed-only.labelKeys` | `[]` | The label keys that the drover project sync can change on a namespace. List each key of `projectSync.labelKeys` and the key in `projectSync.nameLabel` of the drover chart. |
| `policies.project-sync-writes-managed-only.annotationKeys` | `[]` | The annotation keys that the drover project sync can change on a namespace. List each key of `projectSync.annotationKeys` and the key in `projectSync.nameAnnotation` of the drover chart. |
| `globalContextEntries.<name>.enabled` | not set | By default, a Kyverno GlobalContextEntry is installed only when an enabled policy needs it. Set the value to `true` or `false` to override this default. |
