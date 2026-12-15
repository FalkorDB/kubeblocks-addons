# FalkorDB

FalkorDB is an open source (SSPL licensed) in-memory graph database based on Redis. This example shows how it can be managed in Kubernetes with KubeBlocks.

## Features In KubeBlocks

### Lifecycle Management

|   Topology       | Horizontal<br/>scaling | Vertical <br/>scaling | Expand<br/>volume | Restart   | Stop/Start | Configure | Expose | Switchover |
|------------------|------------------------|-----------------------|-------------------|-----------|------------|-----------|--------|------------|
| replication     | Yes                    | Yes                   | Yes              | Yes       | Yes        | Yes       | Yes    | Yes      |
| standalone      | Yes                    | Yes                   | Yes              | Yes       | Yes        | Yes       | Yes    | N/A      |
| sharding      | Yes                    | Yes                   | Yes              | Yes       | Yes        | Yes       | Yes    | Yes      |

### Backup and Restore

| Feature     | Method | Description |
|-------------|--------|------------|
| Full Backup | datafile  | uses `redis-cli BGSAVE` command to backup data |
| Continuous Backup | aof | continuously perform incremental backups by archiving Append-Only Files (AOF), for replication and sharded clusters |

### Versions

| Major Versions | Description |
|---------------|-------------|
| 4.0           | 4.20.2, 4.20.1, 4.18.11, 4.18.8, 4.14.12, 4.14.10, 4.12.5 |

## Prerequisites

- Kubernetes cluster >= v1.21
- `kubectl` installed, refer to [K8s Install Tools](https://kubernetes.io/docs/tasks/tools/)
- Helm, refer to [Installing Helm](https://helm.sh/docs/intro/install/)
- KubeBlocks installed and running, refer to [Install Kubeblocks](../docs/prerequisites.md). The addon is tested against a single KubeBlocks version and some capabilities are unavailable or silently broken on others — see [COMPATIBILITY.md](COMPATIBILITY.md).
- FalkorDB Addon Enabled, refer to [Install Addons](../docs/install-addon.md)
- Create K8s Namespace `demo`, to keep resources created in this tutorial isolated:

  ```bash
  kubectl create ns demo
  ```

## Examples

### Create

Create a FalkorDB replication cluster with two components, one for FalkorDB, and one for Sentinel[^1].

For optimal reliability, you should run at least three Sentinel replicas. Having three or more Sentinels ensures a quorum can be reached during failover decisions, maintaining the high availability of your FalkorDB deployment.

```yaml
# cat examples/falkordb/cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
metadata:
  name: falkordb-replication
  namespace: demo
spec:
  # Specifies the behavior when a Cluster is deleted.
  # Valid options are: [DoNotTerminate, Delete, WipeOut] (`Halt` is deprecated since KB 0.9)
  # - `DoNotTerminate`: Prevents deletion of the Cluster. This policy ensures that all resources remain intact.
  # - `Delete`: Extends the `Halt` policy by also removing PVCs, leading to a thorough cleanup while removing all persistent data.
  # - `WipeOut`: An aggressive policy that deletes all Cluster resources, including volume snapshots and backups in external storage. This results in complete data removal and should be used cautiously, primarily in non-production environments to avoid irreversible data loss.
  terminationPolicy: Delete
  # Specifies the name of the ClusterDefinition to use when creating a Cluster.
  # Note: DO NOT UPDATE THIS FIELD
  # The value must be `postgresql` to create a PostgreSQL Cluster
  clusterDef: falkordb
  # Specifies the name of the ClusterTopology to be used when creating the
  # Cluster.
  topology: replication
  # Specifies a list of ClusterComponentSpec objects used to define the
  # individual Components that make up a Cluster.
  # This field allows for detailed configuration of each Component within the Cluster
  componentSpecs:
    - name: falkordb
      # ServiceVersion specifies the version of the Service expected to be
      # provisioned by this Component.
      # Valid options are: [4.20.2, 4.20.1, 4.18.11, 4.18.8, 4.14.12, 4.14.10, 4.12.5]
      serviceVersion: "4.12.5"
      # Determines whether metrics exporter information is annotated on the
      # Component's headless Service.
      # Valid options are [true, false]
      disableExporter: false
      # Specifies the desired number of replicas in the Component
      replicas: 2
      # Specifies the resources required by the Component.
      resources:
        limits:
          cpu: '0.5'
          memory: 0.5Gi
        requests:
          cpu: '0.5'
          memory: 0.5Gi
      # Specifies a list of PersistentVolumeClaim templates that define the storage
      # requirements for the Component.
      volumeClaimTemplates:
        # Refers to the name of a volumeMount defined in
        # `componentDefinition.spec.runtime.containers[*].volumeMounts
        - name: data
          spec:
            # The name of the StorageClass required by the claim.
            # If not specified, the StorageClass annotated with
            # `storageclass.kubernetes.io/is-default-class=true` will be used by default
            storageClassName: ""
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                # Set the storage size as needed
                storage: 20Gi
    - name: falkordb-sent
      serviceVersion: "4.12.5"
      replicas: 3
      resources:
        limits:
          cpu: '0.5'
          memory: 0.5Gi
        requests:
          cpu: '0.5'
          memory: 0.5Gi
      # Specifies a list of PersistentVolumeClaim templates that define the storage
      # requirements for the Component.
      volumeClaimTemplates:
        # Refers to the name of a volumeMount defined in
        # `componentDefinition.spec.runtime.containers[*].volumeMounts
        - name: data
          spec:
            # The name of the StorageClass required by the claim.
            # If not specified, the StorageClass annotated with
            # `storageclass.kubernetes.io/is-default-class=true` will be used by default
            storageClassName: ""
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                # Set the storage size as needed
                storage: 20Gi

```

```bash
kubectl apply -f examples/falkordb/cluster.yaml
```

A cluster named `falkordb-replication` will be created with 1 primary pod, 1 secondary pod, and 3 sentinel pods.

```bash
kubectl get -n demo cluster falkordb-replication # get cluster info
kubectl get pod -n demo -l app.kubernetes.io/instance=falkordb-replication # get all pods of the cluster
```

> [!NOTE]
> If all Pods are running, but the cluster status is still `Creating`, you may need to wait for a while until all FalkorDB Pods are ready with corresponding Roles.

To check the role of each FalkorDB pod, you can use the following command:

```bash
# replace `falkordb-replication` with your cluster name
kubectl get po -n demo -l app.kubernetes.io/instance=falkordb-replication,apps.kubeblocks.io/component-name=falkordb -L kubeblocks.io/role
```

#### Why the Sentinel starts first?

The Sentinel (based on the Redis Sentinel) is a high availability solution for FalkorDB (Redis). It provides monitoring, notifications, and automatic failover for FalkorDB instances.

Each FalkorDB replica, from the FalkorDB component, upon startup, will connect to the Sentinel instances to get the current leader and follower information. It needs to determine:

- Whether it should act as the primary (master) node.
- If not, which node is the current primary to replicate from.

In more detail, each FalkorDB replica will:

1. Check for Existing Primary Node
    - Queries the Sentinel to find out if a primary node is already elected.
    - Retrieve the primary's address and port.
1. Initialize as Primary if Necessary
    - If no primary is found (e.g., during initial cluster setup), it configures the current FalkorDB instance to become the primary.
    - Updates FalkorDB configuration to disable replication.
1. Configure as Replica if Primary Exists
    - If a primary is found, it sets up the current FalkorDB instance as a replica.
    - Updates the FalkorDB configuration with the `replicaof` directive pointing to the primary's address and port.
    - Initiates replication to synchronize data from the primary.

KubeBlocks ensures that the Sentinel starts first to provide the necessary information for the FalkorDB replicas to initialize correctly. Such dependency is well-expressed in the KubeBlocks CRD `ClusterDefinition` ensuring the correct startup order.

More details on how components for the `replication` topology are started, upgraded can be found in:

```bash
kubectl get cd falkordb -oyaml | yq '.spec.topologies[] | select(.name=="replication") | .orders'
```

The same order applies to updates, including starting a stopped cluster: a
FalkorDB replica with data refuses to start while no Sentinel is up.

#### Sentinel settings

The Sentinels monitor the primary with the settings below. Set them for one
database through `env` on its FalkorDB (data) component, when the cluster is
created. KubeBlocks adds that env to every container of the component, the
lifecycle actions included, and the `postProvision` action registers the
primary with these values:

| Env | Sentinel setting | Default |
|---|---|---|
| `SENTINEL_QUORUM` | quorum (`SENTINEL monitor`, then `SENTINEL SET`) | `2` |
| `SENTINEL_DOWN_AFTER_MILLISECONDS` | `down-after-milliseconds` | `30000` |
| `SENTINEL_FAILOVER_TIMEOUT` | `failover-timeout` (ms) | `60000` |
| `SENTINEL_PARALLEL_SYNCS` | `parallel-syncs` | `1` |

```yaml
# snippet of cluster.yaml
spec:
  componentSpecs:
    - name: falkordb
      env:
        - name: SENTINEL_DOWN_AFTER_MILLISECONDS
          value: "30000"
```

Each value has to be a positive integer of at most 2147483647; any other value
fails the registration, so the cluster does not come up with a setting nobody
asked for. Keep the quorum at most the number of Sentinels, or no failover can
ever happen.

`down-after-milliseconds` is how long the primary has to stay unreachable
before it is failed over. The 30 s default rides out a primary that restarts:
it is back in about 5 s, and with a shorter time Sentinel fails it over just
after it has restarted and taken writes, which the failover then discards. A
primary that is really gone (a lost node) is failed over about 30 s after it
went.

The settings are applied when the cluster is created. A Sentinel that joins
later, or one rebuilt with the `falkordb-register-to-sentinel` OpsDefinition,
copies them from the Sentinels already running, so a change made later with
`SENTINEL SET` on every Sentinel is kept. The start script reads
`down-after-milliseconds` from the Sentinels, and the switchover reads both
`down-after-milliseconds` and `failover-timeout`; each uses the env only when no
Sentinel answers. The switchover pauses writes for at most the
`down-after-milliseconds` and watches a failover for the `failover-timeout` and
15 s more.

#### Switchover

A switchover loses no acknowledged write when it completes within the write
pause: it pauses writes on the primary (`CLIENT PAUSE <down-after-milliseconds>
WRITE`), waits until every replica it can reach, and the candidate, has applied
the primary's whole `master_repl_offset`, asks Sentinel to fail over, makes the
old primary a replica of the new one (a partial resync through PSYNC2) and
unpauses. When the replicas don't catch up within the pause, it unpauses and
fails without promoting anything. A failover that hasn't switched by the end of
the pause is still watched, and the old primary demoted as soon as it does;
writes it took in between may be lost, and the outcome says so.

Each run that paused writes prints one line in its output
(`/tmp/switchover.log`) and tries to append it to the log of the container it
runs in. KubeBlocks runs the switchover action in the `kbagent` container of
the old primary's pod (with the `falkordb` container's mounts), so the line is
in that container's log (`kubectl logs -n <namespace> <old primary> -c
kbagent`). Writing to that log is best effort: when it fails, the run goes on
and only its own output has the line.

```
falkordb-switchover-outcome {"version":1,"result":"succeeded","at":"2026-12-07T10:00:00Z","oldPrimary":"db-falkordb-0","newPrimary":"db-falkordb-1","newPrimaryAddress":"db-falkordb-1.db-falkordb-headless.ns.svc.cluster.local:6379","writePauseMs":840,"writePauseLimitMs":30000,"pauseExpired":false,"handoverOffset":184211,"newPrimarySecondReplOffset":184212}
```

`writePauseMs` is how long writes were paused, never more than
`writePauseLimitMs`, the most they could be. `handoverOffset` is the primary's
replication offset that every replica had reached while writes were paused,
and `newPrimarySecondReplOffset` the new primary's `second_repl_offset`, or
`null` when it couldn't be read. It is at least `handoverOffset + 1` when the
new primary had everything the replicas had while writes were paused, and can
be a few bytes more: the old primary still sends replication PINGs while
writes are paused, but no client write. `pauseExpired` is true when the failover went ahead but the pause ran
out before the old primary was demoted, so it may have taken writes that are
lost; a run that stopped before failing over (replicas not caught up) leaves
it false. `newPrimary` and `newPrimaryAddress` are there whenever Sentinel
switched the primary, even in a failed run; when the run then confirmed which
pod is the primary (the candidate, or another replica), they and
`newPrimarySecondReplOffset` all describe that pod. A failed run has
`"result":"failed"` and a `reason`: `replicas-not-caught-up`,
`sentinel-did-not-switch`, `old-primary-not-demoted` (the pause ran out before
the old primary became a replica), `candidate-not-promoted` (another replica
is the primary), `candidate-unconfirmed` (the switch happened, but no pod
could be confirmed as the primary afterwards) or `interrupted` (the run was
stopped, as by the preStop hand-over's timeout, before it finished; writes stay
paused until the pause ends on its own, and `pauseExpired` is true when
Sentinel had been asked to fail over and the old primary was not yet seen to
be a replica).

#### Default password

Unless the Cluster names a Secret for the `default` account, KubeBlocks
generates its password, a different one for each cluster. Releases of this
addon before this change generated it from a fixed seed, and KubeBlocks
derives the password from the seed alone, so every cluster they created has
the same password, which anyone who reads this chart can work out. Moving such
a cluster to a newer release keeps that password, since KubeBlocks doesn't
regenerate the password of an account it already created. Restoring one of
its backups can bring back the password it was taken with too. Such a cluster
keeps the shared password until it is changed.

KubeBlocks generates the password with Go's `math/rand`, seeded from the
current time, not with a cryptographic random generator, and the password is
10 characters long. To use a stronger one, put it in a Secret and name the
Secret in the component's `systemAccounts`. The Sentinel component has a
`default` account of its own, so give it one separately if it should use a
Secret too:

```yaml
# snippet of cluster.yaml
spec:
  componentSpecs:
    - name: falkordb
      systemAccounts:
        - name: default
          secretRef:
            name: falkordb-default-password  # holds a `password` key
            namespace: demo
    - name: falkordb-sent
      systemAccounts:
        - name: default
          secretRef:
            name: falkordb-sent-default-password
            namespace: demo
```

#### Move a replication cluster to another addon version

Each addon version installs its own ComponentDefinitions, such as
`falkordb-4-1.8.3` and `falkordb-sent-4-1.8.3`. To move a replication cluster to
another version, change the FalkorDB component's `componentDef` first, and the
Sentinel's only once the FalkorDB component runs on its new definition:

```bash
# A Component's RoleBinding names its definition's ClusterRole, and a roleRef
# can't change: KubeBlocks can't update it to the new definition's and the
# move stalls. Once the Component names the new definition, delete the
# RoleBinding; KubeBlocks recreates it for the new one.
move() { # <component> <index in spec.componentSpecs> <definition>
  kubectl patch cluster falkordb-replication -n demo --type=json \
    -p "[{\"op\":\"replace\",\"path\":\"/spec/componentSpecs/$2/componentDef\",\"value\":\"$3\"}]"
  until [ "$(kubectl get component "falkordb-replication-$1" -n demo -o jsonpath='{.spec.compDef}')" = "$3" ]; do
    sleep 2
  done
  kubectl delete rolebinding "kb-falkordb-replication-$1" -n demo --ignore-not-found
}

# 1. The FalkorDB component (index 0 in examples/falkordb/cluster.yaml)
move falkordb 0 falkordb-4-1.8.3
# 2. Wait until it runs on the new definition: its controller acted on that
#    spec (generation = observedGeneration), and it is Running, which it is
#    only once every pod was updated
while :; do
  set -- $(kubectl get component falkordb-replication-falkordb -n demo \
    -o jsonpath='{.metadata.generation} {.status.observedGeneration} {.status.phase}')
  [ "$1" = "$2" ] && [ "$3" = Running ] && break
  sleep 10
done
# 3. Then the Sentinel (index 1)
move falkordb-sent 1 falkordb-sent-4-1.8.3
```

Changing both in one write moves the Sentinel first, by the update order
above. A FalkorDB component on an addon version before `1.8.3` finds its
Sentinel's password, pod list and port only on a Sentinel definition of its own
version, so it is left without the password, and a replica with data then
crash-loops on `NOAUTH`. From `1.8.3` the FalkorDB component finds a Sentinel
of any version. A move to a version before `1.8.3` has the problem either way;
move to `1.8.3` or later.

### Horizontal scaling

#### Scale-out

Horizontal scaling out FalkorDB component by adding ONE more replica:

```yaml
# cat examples/falkordb/scale-out.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-scale-out
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  type: HorizontalScaling
  # Lists HorizontalScaling objects, each specifying scaling requirements for a Component, including desired total replica counts, configurations for new instances, modifications for existing instances, and instance downscaling options
  horizontalScaling:
    # Specifies the name of the Component.
  - componentName: falkordb
    # Specifies the replica changes for scaling in components
    scaleOut:
      # Specifies the replica changes for the component.
      # add one more replica to current component
      replicaChanges: 1

```

```bash
kubectl apply -f examples/falkordb/scale-out.yaml
```

After applying the operation, you will see a new pod created and the cluster status goes from `Updating` to `Running`, and the newly created pod has a new role `secondary`.

And you can check the progress of the scaling operation with following command:

```bash
kubectl describe -n demo ops falkordb-scale-out
```

#### Scale-in

Horizontal scaling in FalkorDB component by removing ONE replica:

```yaml
# cat examples/falkordb/scale-in.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-scale-in
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  type: HorizontalScaling
  # Lists HorizontalScaling objects, each specifying scaling requirements for a Component, including desired total replica counts, configurations for new instances, modifications for existing instances, and instance downscaling options
  horizontalScaling:
    # Specifies the name of the Component.
  - componentName: falkordb
    # Specifies the replica changes for scaling in components
    scaleIn:
      # Specifies the replica changes for the component.
      # add one more replica to current component
      replicaChanges: 1
```

```bash
kubectl apply -f examples/falkordb/scale-in.yaml
```

#### Scale-in/out using Cluster API

Alternatively, you can update the `replicas` field in the `spec.componentSpecs.replicas` section to your desired non-zero number.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      replicas: 2 # decrease `replicas` for scaling in, and increase for scaling out
      disableExporter: false
```

### Vertical scaling

Vertical scaling involves increasing or decreasing resources to an existing database cluster.
Resources that can be scaled include:, CPU cores/processing power and Memory (RAM).

Vertical scaling up or down requests and limits cpu or memory resource for FalkorDB component:

```yaml
# cat examples/falkordb/verticalscale.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-verticalscaling
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  type: VerticalScaling
  # Lists VerticalScaling objects, each specifying a component and its desired compute resources for vertical scaling.
  verticalScaling:
  - componentName: falkordb
    # VerticalScaling refers to the process of adjusting the compute resources (e.g., CPU, memory) allocated to a Component. It defines the parameters required for the operation.
    requests:
      cpu: '1'
      memory: 1Gi
    limits:
      cpu: '1'
      memory: 1Gi

```

```bash
kubectl apply -f examples/falkordb/verticalscale.yaml
```

You will observe that the `follower` pods are recreated first, followed by the `leader` pod, to ensure the availability of the cluster.

#### Scale-up/down using Cluster API

Alternatively, you may update `spec.componentSpecs.resources` field to the desired resources for vertical scale.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      replicas: 2 # decrease `replicas` for scaling in, and increase for scaling out
      resources:
        requests:
          cpu: "1"       # Update the resources to your need.
          memory: "2Gi"  # Update the resources to your need.
        limits:
          cpu: "2"       # Update the resources to your need.
          memory: "4Gi"  # Update the resources to your need.
```

### Expand volume

Volume expansion is the ability to increase the size of a Persistent Volume Claim (PVC) after it's created. It is introduced in Kubernetes v1.11 and goes GA in Kubernetes v1.24. It allows Kubernetes users to simply edit their PersistentVolumeClaim objects without requiring any downtime at all if possible.

> [!NOTE]
> Make sure the storage class you use supports volume expansion.

Check the storage class with following command:

```bash
kubectl get storageclass
```

If the `ALLOWVOLUMEEXPANSION` column is `true`, the storage class supports volume expansion.

If you don't have a storage class that supports volume expansion, you can create a new one. Please refer to [CSI drivers](https://kubernetes-csi.github.io/docs/drivers.html) for more information.

To increase size of volume storage with the FalkorDB component in the cluster:

```yaml
# cat examples/falkordb/volumeexpand.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-volumeexpansion
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  type: VolumeExpansion
  # Lists VolumeExpansion objects, each specifying a component and its corresponding volumeClaimTemplates that requires storage expansion.
  volumeExpansion:
    # Specifies the name of the Component.
  - componentName: falkordb
    # volumeClaimTemplates specifies the storage size and volumeClaimTemplate name.
    volumeClaimTemplates:
    - name: data
      storage: 30Gi

```

```bash
kubectl apply -f examples/falkordb/volumeexpand.yaml
```

Once you've done the change, check the `status.conditions` field of the PVC to see if the resize has completed.

#### Volume expansion using Cluster API

Alternatively, you may update the `spec.componentSpecs.volumeClaimTemplates.spec.resources.requests.storage` field to the desired size.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      replicas: 2
      volumeClaimTemplates:
        - name: data
          spec:
            storageClassName: "<you-preferred-sc>"
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                storage: 30Gi  # specify new size, and make sure it is larger than the current size
```

### Restart

Restart the specified components in the cluster

```yaml
# cat examples/falkordb/restart.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-restart
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  type: Restart
  # Lists Components to be restarted. ComponentOps specifies the Component to be operated on.
  restart:
    # Specifies the name of the Component.
  - componentName: falkordb

```

```bash
kubectl apply -f examples/falkordb/restart.yaml
```

### Stop

Stop the cluster will release all the pods of the cluster, but the storage will be retained. It is useful when you want to save the cost of the cluster.

To stop the all component (without specifying the component name) in the cluster:

```yaml
# cat examples/falkordb/stop.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-stop
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  type: Stop

```

```bash
kubectl apply -f examples/falkordb/stop.yaml
```

#### Stop using Cluster API

Alternatively, you may stop the cluster by setting all `spec.componentSpecs.stop` field to `true`.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      stop: true  # set stop `true` to stop the component
      replicas: 2
      ...
    - name: falkordb-sent
      stop: true  # set stop `true` to stop the component
      replicas: 3
      ....
```

### Start

Start the stopped cluster

```yaml
# cat examples/falkordb/start.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-start
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  type: Start

```

```bash
kubectl apply -f examples/falkordb/start.yaml
```

#### Start using Cluster API

Alternatively, you may start the cluster by setting all `spec.componentSpecs.stop` field to `false`.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      stop: false  # set to `false` (or remove this field) to start the component
      replicas: 2
    - name: falkordb-sent
      stop: false  # set stop `true` to stop the component
      replicas: 3
      ....
```

### Reconfigure

A database reconfiguration is the process of modifying database parameters, settings, or configurations to improve performance, security, or availability. The reconfiguration can be either:

- Dynamic: Applied without restart, through `CONFIG SET` on every pod
- Static: Requires database restart, the pods are restarted one by one
- Immutable: Owned by the addon (data and ACL files, ports, TLS material, replication and cluster wiring, announced addresses) and refused by KubeBlocks

Which parameters fall in each category is listed in [`config/falkordb-config-effect-scope.yaml`](https://github.com/FalkorDB/kubeblocks-addons/blob/main/addons/falkordb/config/falkordb-config-effect-scope.yaml). Any parameter that isn't listed there as dynamic or immutable is static.

Reconfigure parameters with the specified components in the cluster:

```yaml
# cat examples/falkordb/configure.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-reconfiguring
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  # Instructs the system to bypass pre-checks (including cluster state checks and customized pre-conditions hooks) and immediately execute the opsRequest, except for the opsRequest of 'Start' type, which will still undergo pre-checks even if `force` is true.  Note: Once set, the `force` field is immutable and cannot be updated.
  force: false
  # Specifies a component and its configuration updates. This field is deprecated and replaced by `reconfigures`.
  reconfigures:
    # Specifies the name of the Component.
  - componentName: falkordb
   # Contains a list of ConfigurationItem objects, specifying the Component's configuration template name, upgrade policy, and parameter key-value pairs to be updated.
    parameters:
      # Represents the name of the parameter that is to be updated.
    - key: maxclients
      # Represents the parameter values that are to be updated.
      # KubeBlocks ignores a nil or empty value, so to empty a parameter set it to '""' instead.
      value: '10001'
  # Specifies the maximum number of seconds the OpsRequest will wait for its start conditions to be met before aborting. If set to 0 (default), the start conditions must be met immediately for the OpsRequest to proceed.
  preConditionDeadlineSeconds: 0
  type: Reconfiguring
```

```bash
kubectl apply -f examples/falkordb/configure.yaml
```

This example will change the `maxclients` to `10001` for the FalkorDB component.
`maxclients` in FalkorDB specifies the maximum number of simultaneous client connections the server will accept. Once this limit is reached, FalkorDB will start rejecting new connections until existing clients disconnect.

> [!NOTE]
> It is defined as a dynamic parameter, which means it is applied to the running servers without restarting the FalkorDB component.

To empty a parameter whose default is empty, such as `notify-keyspace-events`, set its value to the quoted empty string `'""'`. KubeBlocks ignores a value that is really empty, and removing a parameter (a `nil` value) leaves the old value in place.

To verify the reconfiguration, you can connect to the FalkorDB pod and check the configuration with the following command:

```bash
falkordb> config get maxclients
```

And the output should be:

```bash
1) "maxclients"
2) "10001"     # where 10001 is the new value set in the reconfiguration
```

### Backup

> [!IMPORTANT]
> Before you start, please create a `BackupRepo` to store the backup data. Refer to [BackupRepo](../docs/create-backuprepo.md) for more details.

You may find the supported backup methods in the `BackupPolicy` of the cluster, e.g. `falkordb-replication-falkordb-backup-policy` in this case, and find how these methods will be scheduled in the `BackupSchedule` of the cluster, e.g.. `falkordb-replication-falkordb-backup-schedule` in this case.

To the the list of backup policies and schedules, you can use the following command:

```bash
kubectl get backuppolicy -n demo falkordb-replication-falkordb-backup-policy -oyaml | yq '.spec.backupMethods[].name'
```

And the output should be like:

```yaml
datafile  # for base backup
aof       # for pitr
volume-snapshot # for snapshot backup, make sure the storage class supports volume snapshot
```

#### Full Backup

To create a backup for the reids component in the cluster:

```yaml
# cat examples/falkordb/backup.yaml
apiVersion: dataprotection.kubeblocks.io/v1alpha1
kind: Backup
metadata:
  name: falkordb-backup-datafile
  namespace: demo
spec:
  # Specifies the backup method name that is defined in the backup policy.
  # - datafile
  # - volume-snapshot
  # - aof
  backupMethod: datafile
  # Specifies the backup policy to be applied for this backup.
  backupPolicyName: falkordb-replication-falkordb-backup-policy
  # Determines whether the backup contents stored in the backup repository should be deleted when the backup custom resource(CR) is deleted. Supported values are `Retain` and `Delete`.
  # - `Retain` means that the backup content and its physical snapshot on backup repository are kept.
  # - `Delete` means that the backup content and its physical snapshot on backup repository are deleted.
  deletionPolicy: Delete

```

```bash
kubectl apply -f examples/falkordb/backup.yaml
```

It will trigger a backup operation for the FalkorDB component using `redis-cli BGSAVE` command against one secondary pod.
After the operation, you will see a `Backup` is created

```bash
kubectl get backup -n demo -l app.kubernetes.io/instance=falkordb-replication
```

Information, such as `path`, `timeRange` about the backup will be recorded into the `Backup` resource.

#### Continuous Backup

FalkorDB Append Only Files(AOFs) record every write operation received by the server, in the order they were processed, which allows FalkorDB to reconstruct the dataset by replaying these commands.
KubeBlocks supports continuous backup for the FalkorDB component by archiving Append-Only Files (AOF). It will process incremental AOF files, update base AOF file, purge expired files and save backup status (records metadata about the backup process, such as total size and timestamps, to the `Backup` resource).

To create a continuous backup for the falkordb component, you should follow the steps below:

1. set variable `aof-timestamp-enabled` to `yes`

```yaml
# cat examples/falkordb/reconfigure-aof.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-reconfigure-aof
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  # Instructs the system to bypass pre-checks (including cluster state checks and customized pre-conditions hooks) and immediately execute the opsRequest, except for the opsRequest of 'Start' type, which will still undergo pre-checks even if `force` is true.  Note: Once set, the `force` field is immutable and cannot be updated.
  force: false
  # Specifies a component and its configuration updates. This field is deprecated and replaced by `reconfigures`.
  reconfigures:
    # Specifies the name of the Component.
  - componentName: falkordb
    parameters:
      # Represents the name of the parameter that is to be updated.
    - key: aof-timestamp-enabled
      value: 'yes'
  # Specifies the maximum number of seconds the OpsRequest will wait for its start conditions to be met before aborting. If set to 0 (default), the start conditions must be met immediately for the OpsRequest to proceed.
  preConditionDeadlineSeconds: 0
  type: Reconfiguring
```

```bash
kubectl apply -f examples/falkordb/reconfigure-aof.yaml
```

> [!IMPORTANT]
> Once `aof-timestamp-enabled` is on, FalkorDB will include timestamp in the AOF file.
> It may have following side effects: storage overhead, performance overhead (write latency).
> It is not recommended to enable this feature when you have high write throughput, or you have limited storage space.

1. enable continuous backup

update the `BackupSchedule` to enable the `aof` method.

```yaml
apiVersion: dataprotection.kubeblocks.io/v1alpha1
kind: BackupSchedule
metadata:
  name: falkordb-replication-falkordb-backup-policy
  namespace: demo
spec:
  backupPolicyName: falkordb-replication-falkordb-backup-policy
  schedules:
  - backupMethod: datafile
    # ┌───────────── minute (0-59)
    # │ ┌───────────── hour (0-23)
    # │ │ ┌───────────── day of month (1-31)
    # │ │ │ ┌───────────── month (1-12)
    # │ │ │ │ ┌───────────── day of week (0-6) (Sunday=0)
    # │ │ │ │ │
    # 0 18 * * *
    # schedule this job every day at 6:00 PM (18:00).
    cronExpression: 0 18 * * * # update the cronExpression to your need
    enabled: false # set to `true` to schedule base backup periodically
    retentionPeriod: 7d # set the retention period to your need
  - backupMethod: aof
    cronExpression: 0 18 * * 0
    enabled: true     # set this to `true` to enable continous backup
    retentionPeriod: 7d
  - backupMethod: volume-snapshot
    cronExpression: 0 18 * * 0
    enabled: false   # set to `true` to schedule base backup using volume snapshot periodically
    retentionPeriod: 7d
```

#### Continuous Backup of a Sharded Cluster

Sharded clusters (`topology: cluster`) offer the `aof` method too. `aof-timestamp-enabled` is already `yes` in their configuration, so the only step is to enable the `aof` method in the sharding's `BackupSchedule`.

The continuous `Backup` runs one archiver per shard, each a target of the same `Backup`. Like the other backup methods of a sharded cluster, it archives a replica of each shard, or the primary when the shard has no replica, and picks the pod again after a failover. Each shard's archive covers its own time range, and the `Backup` reports:

- `status.timeRange`: the time every shard covers (the latest start and the earliest end). This is the window a restore can ask for. While any shard has archived nothing yet, or the shards share no time, there is no `timeRange`.
- `status.extras`: each shard's own range, as `{"shard": "<target>", "start": "...", "end": "..."}`.

To restore a sharded cluster to a point in time, name the continuous `Backup` and a `restoreTime` inside `status.timeRange`, keyed by the sharding name:

```yaml
metadata:
  annotations:
    kubeblocks.io/restore-from-backup: '{"shard":{"name":"<continuous backup>","namespace":"demo","volumeRestorePolicy":"Parallel","restoreTime":"<a time inside status.timeRange>"}}'
```

Every shard of the new cluster replays one source shard's archive, cut at the same `restoreTime`, and writes the result through the new cluster, so each key lands on the shard that owns its slot in the new cluster. The new cluster must have as many shards as the source. It assigns its own slot layout; it does not reproduce the source's slot ownership.

Every archiver republishes its shard's range every 15 seconds, and a range not republished for 5 minutes is left out. A shard removed by a scale-in leaves its archive in the `Backup`, and its range drops out of the window, which keeps following the live shards. A live shard whose archiver stops drops out the same way, and the window is withdrawn until it archives again. Restoring to a time before the scale-in still needs a new cluster with as many shards as the source had then.

> [!NOTE]
> The shards agree on the restore time to the precision of the AOF timestamps (one second) and of the clocks of the nodes the shards run on.
> Writes made within the second of `restoreTime` are kept, and a write that touched several shards (for example a client writing keys of different slots one after another) can come back on one shard and not another if it spans that second.
>
> A replica stamps a write with the time it applies it, not the time the primary committed it. While a replica lags, a write committed just before `restoreTime` can be stamped after it and left out of the restore. The writes at risk are those within the replication lag of `restoreTime`, usually milliseconds.

#### Backup using Cluster API

Alternatively, you may update `spec.backup` field to the desired backup method.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  # Specifies the backup configuration of the Cluster.
  backup:
    cronExpression: 0 18 * * *
    enabled: true     #  Specifies whether automated backup is enabled for the Cluster.
    method: datafile  #  Specifies the backup method to use, as defined in backupPolicy
    pitrEnabled: true #  Specifies whether to enable point-in-time recovery
    retentionPeriod: 7d # set the retention period to your need
    # Specifies the name of the BackupRepo to use for storing backups
    # If not specified, the default BackupRepo will be used.
    # `default` BackupRepo is the one annotated with `dataprotection.kubeblocks.io/is-default-repo=true`
    repoName: kb-oss
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      ...
```

### Restore

To restore a new cluster from a Backup:

```yaml
# cat examples/falkordb/restore.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
metadata:
  name: falkordb-replication-restore
  namespace: demo
spec:
  restore:
    source:
      apiGroup: dataprotection.kubeblocks.io
      kind: Backup
      name: falkordb-backup-datafile
      namespace: demo
    parameters:
      dataprotection.kubeblocks.io/volume-restore-policy: Parallel
  terminationPolicy: Delete
  clusterDef: falkordb
  topology: replication
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      disableExporter: false
      replicas: 2
      resources:
        limits:
          cpu: '0.5'
          memory: 0.5Gi
        requests:
          cpu: '0.5'
          memory: 0.5Gi
      volumeClaimTemplates:
        - name: data
          spec:
            storageClassName: ""
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                storage: 20Gi
    - name: falkordb-sent
      serviceVersion: "4.12.5"
      replicas: 3
      resources:
        limits:
          cpu: '0.5'
          memory: 0.5Gi
        requests:
          cpu: '0.5'
          memory: 0.5Gi
      volumeClaimTemplates:
        - name: data
          spec:
            storageClassName: ""
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                storage: 20Gi
```

```bash
kubectl apply -f examples/falkordb/restore.yaml
```

### Expose

Expose a cluster with a new endpoint

#### Enable

```yaml
# cat examples/falkordb/expose-enable.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-expose-enable
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  # Lists Expose objects, each specifying a Component and its services to be exposed.
  expose:
    # Specifies the name of the Component.
  - componentName: falkordb
    # Specifies a list of OpsService. When an OpsService is exposed, a corresponding ClusterService will be added to `cluster.spec.services`.
    services:
    - name: internet
      # Determines how the Service is exposed. Defaults to 'ClusterIP'.
      # Valid options are `ClusterIP`, `NodePort`, and `LoadBalancer`.
      serviceType: LoadBalancer
      # Contains cloud provider related parameters if ServiceType is LoadBalancer.
      # Following is an example for Aliyun ACK, please adjust the following annotations as needed.
      annotations:
        service.beta.kubernetes.io/alibaba-cloud-loadbalancer-address-type: internet
        service.beta.kubernetes.io/alibaba-cloud-loadbalancer-charge-type: ""
        service.beta.kubernetes.io/alibaba-cloud-loadbalancer-spec: slb.s1.small
      # Specifies a role to target with the service.
      # If specified, the service will only be exposed to pods with the matching
      # role.
      roleSelector: primary
    # Indicates whether the services will be exposed. 'Enable' exposes the services. while 'Disable' removes the exposed Service.
    switch: Enable
  # Specifies the maximum number of seconds the OpsRequest will wait for its start conditions to be met before aborting. If set to 0 (default), the start conditions must be met immediately for the OpsRequest to proceed.
  preConditionDeadlineSeconds: 0
  type: Expose

```

```bash
kubectl apply -f examples/falkordb/expose-enable.yaml
```

#### Disable

```yaml
# cat examples/falkordb/expose-disable.yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-expose-disable
  namespace: demo
spec:
  # Specifies the name of the Cluster resource that this operation is targeting.
  clusterName: falkordb-replication
  # Lists Expose objects, each specifying a Component and its services to be exposed.
  expose:
    # Specifies the name of the Component.
  - componentName: falkordb
    # Specifies a list of OpsService. When an OpsService is exposed, a corresponding ClusterService will be added to `cluster.spec.services`.
    services:
    - name: internet
      roleSelector: primary
      serviceType: LoadBalancer
    # Indicates whether the services will be exposed. 'Enable' exposes the services. while 'Disable' removes the exposed Service.
    switch: Disable
  # Specifies the maximum number of seconds the OpsRequest will wait for its start conditions to be met before aborting. If set to 0 (default), the start conditions must be met immediately for the OpsRequest to proceed.
  preConditionDeadlineSeconds: 0
  type: Expose

```

```bash
kubectl apply -f examples/falkordb/expose-disable.yaml
```

#### Expose SVC using Cluster API

Alternatively, you may expose service by updating `spec.services`

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  # append service to the list
  services:
    # add annotation for cloud loadbalancer if
    # services.spec.type is LoadBalancer
    # here we use annotation for alibaba cloud for example
  - annotations:
      service.beta.kubernetes.io/alibaba-cloud-loadbalancer-address-type: internet
    componentSelector: falkordb
    name: falkordb-vpc
    serviceName: falkordb-vpc
    # optional. it specify defined role as selector for the service.
    # onece specified, service will select and route traffic to Pods with the label
    # "kubeblocks.io/role=<specified-role-name>".
    # valid options are: [primary, secondary] for MySQL
    roleSelector: primary
    spec:  # defines the behavior of a K8s service.
      ipFamilyPolicy: PreferDualStack
      ports:
      - name: tcp-falkordb
        # port to expose
        port: 6379
        protocol: TCP
        targetPort: falkordb
      # Determines how the Service is exposed. Defaults to 'ClusterIP'.
      # Valid options are [`ClusterIP`, `NodePort`, and `LoadBalancer`]
      type: LoadBalancer
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      ...
```

If the service is of type `LoadBalancer`, please add annotations for cloud loadbalancer depending on the cloud provider you are using. Here list annotations for some cloud providers:

```yaml
# alibaba cloud
service.beta.kubernetes.io/alibaba-cloud-loadbalancer-address-type: "internet"  # or "intranet"

# aws
service.beta.kubernetes.io/aws-load-balancer-type: nlb  # Use Network Load Balancer
service.beta.kubernetes.io/aws-load-balancer-internal: "true"  # or "false" for internet

# azure
service.beta.kubernetes.io/azure-load-balancer-internal: "true" # or "false" for internet

# gcp
networking.gke.io/load-balancer-type: "Internal" # for internal access
cloud.google.com/l4-rbs: "enabled" # for internet
```

### Observability

There are various ways to monitor the cluster. Here we use Prometheus and Grafana to demonstrate how to monitor the cluster.

#### Installing the Prometheus Operator

You may skip this step if you have already installed the Prometheus Operator.
Or you can follow the steps in [How to install the Prometheus Operator](../docs/install-prometheus.md) to install the Prometheus Operator.

#### Create a Cluster

Create a new cluster with following command:

> [!NOTE]
> Make sure `spec.componentSpecs.disableExporter` is set to `false` when creating cluster.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
    - name: falkordb
      serviceVersion: "4.12.5"
      disableExporter: false # set to `false` to enable exporter
```

```yaml
# cat examples/falkordb/cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
metadata:
  name: falkordb-replication
  namespace: demo
spec:
  # Specifies the behavior when a Cluster is deleted.
  # Valid options are: [DoNotTerminate, Delete, WipeOut] (`Halt` is deprecated since KB 0.9)
  # - `DoNotTerminate`: Prevents deletion of the Cluster. This policy ensures that all resources remain intact.
  # - `Delete`: Extends the `Halt` policy by also removing PVCs, leading to a thorough cleanup while removing all persistent data.
  # - `WipeOut`: An aggressive policy that deletes all Cluster resources, including volume snapshots and backups in external storage. This results in complete data removal and should be used cautiously, primarily in non-production environments to avoid irreversible data loss.
  terminationPolicy: Delete
  # Specifies the name of the ClusterDefinition to use when creating a Cluster.
  # Note: DO NOT UPDATE THIS FIELD
  # The value must be `postgresql` to create a PostgreSQL Cluster
  clusterDef: falkordb
  # Specifies the name of the ClusterTopology to be used when creating the
  # Cluster.
  topology: replication
  # Specifies a list of ClusterComponentSpec objects used to define the
  # individual Components that make up a Cluster.
  # This field allows for detailed configuration of each Component within the Cluster
  componentSpecs:
    - name: falkordb
      # ServiceVersion specifies the version of the Service expected to be
      # provisioned by this Component.
      # Valid options are: [4.20.2, 4.20.1, 4.18.11, 4.18.8, 4.14.12, 4.14.10, 4.12.5]
      serviceVersion: "4.12.5"
      # Determines whether metrics exporter information is annotated on the
      # Component's headless Service.
      # Valid options are [true, false]
      disableExporter: false
      # Specifies the desired number of replicas in the Component
      replicas: 2
      # Specifies the resources required by the Component.
      resources:
        limits:
          cpu: '0.5'
          memory: 0.5Gi
        requests:
          cpu: '0.5'
          memory: 0.5Gi
      # Specifies a list of PersistentVolumeClaim templates that define the storage
      # requirements for the Component.
      volumeClaimTemplates:
        # Refers to the name of a volumeMount defined in
        # `componentDefinition.spec.runtime.containers[*].volumeMounts
        - name: data
          spec:
            # The name of the StorageClass required by the claim.
            # If not specified, the StorageClass annotated with
            # `storageclass.kubernetes.io/is-default-class=true` will be used by default
            storageClassName: ""
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                # Set the storage size as needed
                storage: 20Gi
    - name: falkordb-sent
      serviceVersion: "4.12.5"
      replicas: 3
      resources:
        limits:
          cpu: '0.5'
          memory: 0.5Gi
        requests:
          cpu: '0.5'
          memory: 0.5Gi
      # Specifies a list of PersistentVolumeClaim templates that define the storage
      # requirements for the Component.
      volumeClaimTemplates:
        # Refers to the name of a volumeMount defined in
        # `componentDefinition.spec.runtime.containers[*].volumeMounts
        - name: data
          spec:
            # The name of the StorageClass required by the claim.
            # If not specified, the StorageClass annotated with
            # `storageclass.kubernetes.io/is-default-class=true` will be used by default
            storageClassName: ""
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                # Set the storage size as needed
                storage: 20Gi

```

```bash
kubectl apply -f examples/falkordb/cluster.yaml
```

When the cluster is running, each POD should have a sidecar container, named `metrics` running the postgres-exporter.

#### Create PodMonitor

##### Step 1. Query ScrapePath and ScrapePort

You can retrieve the `scrapePath` and `scrapePort` from pod's exporter container.

```bash
kubectl get po falkordb-replication-falkordb-0 -oyaml | yq '.spec.containers[] | select(.name=="metrics") | .ports'
```

And the expected output is like:

```text
- containerPort: 9121
  name: http-metrics
  protocol: TCP
```

Or you may check the `scrapePath` and `scrapePort` from the headless service of the FalkorDB component.

And the expected output is like:

```text
monitor.kubeblocks.io/path: /metrics
monitor.kubeblocks.io/port: "9121"
monitor.kubeblocks.io/scheme: http
```

Or you may check the `scrapePath` and `scrapePort` from the `ComponentDefinition` of the FalkorDB component.

1. check which container is used for the exporter

```bash
kubectl get cmpd <falkordb-cmpd-name> -oyaml | yq '.spec.exporter'
```

And the expected output is like:

```text
containerName: metrics  # which container for the exporter
scrapePath: /metrics    # scrape path
scrapePort: http-metrics # scrape port
```

##### Step 2. Create PodMonitor

Apply the `PodMonitor` file to monitor the cluster:

```yaml
# cat examples/falkordb/pod-monitor.yaml

apiVersion: monitoring.coreos.com/v1
kind: PodMonitor
metadata:
  name: falkordb-replication-pod-monitor
  namespace: demo
  labels:               # this is labels set in `prometheus.spec.podMonitorSelector`
    release: prometheus
spec:
  jobLabel: app.kubernetes.io/managed-by
  # defines the labels which are transferred from the
  # associated Kubernetes `Pod` object onto the ingested metrics
  # set the lables w.r.t you own needs
  podTargetLabels:
  - app.kubernetes.io/instance
  - app.kubernetes.io/managed-by
  - apps.kubeblocks.io/component-name
  - apps.kubeblocks.io/pod-name
  podMetricsEndpoints:
    - path: /metrics
      port: http-metrics
      scheme: http
  namespaceSelector:
    matchNames:
      - demo
  selector:
    matchLabels:
      apps.kubeblocks.io/component-name: falkordb
```

```bash
kubectl apply -f examples/falkordb/pod-monitor.yaml
```

##### Step 3. Accessing the Grafana Dashboard

Login to the Grafana dashboard and import the dashboard.

The `redis_exporter` used here is provided by [redis_exporter](https://github.com/FalkorDB/redis_exporter)[^3], and more dashboards can be found in the Grafana dashboard store[^2].

> [!NOTE]
> Make sure the labels are set correctly in the `PodMonitor` file to match the dashboard.

Sometimes the default dashboard may not work as expected, you may need to adjust the dashboard to match the labels the metrics are scraped with, in particular, the `job` label. In our case, the `job` variable should be set to `monitoring/falkordb-replication-pod-monitor` in the dashboard.

### Delete

If you want to delete the cluster and all its resource, you can modify the termination policy and then delete the cluster:

```bash
kubectl patch cluster -n demo falkordb-replication -p '{"spec":{"terminationPolicy":"WipeOut"}}' --type="merge"

kubectl delete cluster -n demo falkordb-replication
```

### More Examples to Create a FalkorDB

FalkorDB has various deployment topology, such as standalone, replication, sharding, etc. Here are some examples to create different FalkorDB clusters.

#### Create FalkorDB Replication with NodePort

FalkorDB and Sentinel's advertise port is mainly used for correct node discovery and communication in distributed deployment environments. The advertise port is the port that a FalkorDB or Sentinel node announces to other nodes or clients as its externally accessible service port. This is especially important in containerized, NAT, or port-mapped environments where the actual listening port inside the container may differ from the port exposed to the outside world.

- For FalkorDB, the `cluster-announce-port` configuration allows the node to advertise a different port than the one it listens on. This ensures that other nodes or clients can connect to the correct external port.
- For Sentinel, the `sentinel announce-port` configuration serves a similar purpose, allowing Sentinel nodes to announce the correct external port for inter-node communication and monitoring.

This mechanism solves the problem where the internal and external ports are inconsistent, ensuring reliable communication and failover in FalkorDB and Sentinel clusters.

To access falkordb replication from the outside of K8s cluster, you should create a falkordb replication cluster (with an official FalkorDB Sentinel HA) with `NodePort` service type to advertise addresses.

```yaml
# cat examples/falkordb/cluster-with-nodeport.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
metadata:
  name: falkordb-with-node-port
  namespace: demo
spec:
  terminationPolicy: Delete
  clusterDef: falkordb
  topology: replication
  componentSpecs:
    - name: falkordb
      replicas: 2
      disableExporter: true
      # Component-level services override services defined in referenced ComponentDefinition and expose
      # endpoints that can be accessed by clients
      # This example explicitly override the svc `falkordb-advertised` to use the NodePort
      # This is a per-pod svc.
      services:
        - name: falkordb-advertised
          serviceType: NodePort
          podService: true
      serviceVersion: 4.12.5
      resources:
        limits:
          cpu: "0.5"
          memory: "0.5Gi"
        requests:
          cpu: "0.5"
          memory: "0.5Gi"
      volumeClaimTemplates:
        - name: data
          spec:
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                storage: 20Gi
    - name: falkordb-sent
      replicas: 3
      # Component-level services override services defined in referenced ComponentDefinition and expose
      # endpoints that can be accessed by clients
      # This example explicitly override the svc `sentinel-advertised` to use the NodePort
      # This is a per-pod svc.
      services:
        - name: sentinel-advertised
          serviceType: NodePort
          podService: true
      serviceVersion: 4.12.5
      resources:
        limits:
          cpu: "0.5"
          memory: "0.5Gi"
        requests:
          cpu: "0.5"
          memory: "0.5Gi"
      volumeClaimTemplates:
        - name: data
          spec:
            accessModes:
              - ReadWriteOnce
            storageClassName:
            resources:
              requests:
                storage: 20Gi

```

```bash
kubectl apply -f examples/falkordb/cluster-with-nodeport.yaml
```

This example shows how to create a falkordb replication cluster and override the service type of the `falkordb-advertised` service to `NodePort`.
```yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
  - name: falkordb
    services:
    - name: falkordb-advertised  # override service named `falkordb-advertised` defined in ComponentDefinition
      serviceType: NodePort
      podService: true
# irrelevant lines commited
  - name: falkordb-sent
    services:
    - name: sentinel-advertised  # override service named `sentinel-advertised` defined in ComponentDefinition
      serviceType: NodePort
      podService: true
# irrelevant lines commited
```
Service `falkordb-advertised` and `falkordb-sent` are defined in `ComponentDefinition` name `falkordb-4` and `falkordb-sent-4`.  They are used to to parse the advertised endpoints of the FalkorDB pods and Sentinel Pods.

#### Create FalkorDB Standalone with Extra Configuration

To create a standalone FalkorDB cluster with additional custom configurations that are appended to the `redis.conf` file:

```yaml
# cat examples/falkordb/extra-config.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
metadata:
  name: falkordb-standalone
  namespace: demo
spec:
  terminationPolicy: Delete
  clusterDef: falkordb
  topology: standalone # set topology to standalone
  componentSpecs:
    - name: falkordb
      replicas: 1 # set replica to 1
      resources:
        limits:
          cpu: "0.5"
          memory: "0.5Gi"
        requests:
          cpu: "0.5"
          memory: "0.5Gi"
      volumeClaimTemplates:
        - name: data
          spec:
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                storage: 20Gi
      volumes:
        - name: falkordb-config-extra
          configMap:
            name: falkordb-config-extra
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: falkordb-config-extra
  namespace: demo
data:
  redis.conf: |
    always-show-logo yes
```

```bash
kubectl apply -f examples/falkordb/extra-config.yaml
```

This example demonstrates how to mount an additional ConfigMap containing custom FalkorDB (Redis) configuration parameters. The configuration in the ConfigMap will be appended to the default `redis.conf` file.

```yaml
# snippet of extra-config.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  componentSpecs:
    - name: falkordb
      volumes:
        - name: falkordb-config-extra
          configMap:
            name: falkordb-config-extra
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: falkordb-config-extra
  namespace: demo
data:
  redis.conf: |
    always-show-logo yes
    # Add any additional redis.conf parameters here
```

The volume named `falkordb-config-extra` mounts the ConfigMap, and any configuration parameters defined in the `redis.conf` key will be merged with the base configuration. This allows you to customize FalkorDB behavior without modifying the base configuration templates.

> [!NOTE]
> Make sure to create the ConfigMap in the same namespace as your cluster before creating the cluster resource.

#### Create FalkorDB with Multiple Shards

To create a falkordb sharding cluster (An official distributed FalkorDB)  with 3 shards and 2 replica for each shard:

```yaml
# cat examples/falkordb/cluster-sharding.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
metadata:
  name: falkordb-sharding
  namespace: demo
spec:
  terminationPolicy: Delete
  # Specifies a list of ShardingSpec objects that configure the sharding topology for components of a Cluster. Each ShardingSpec corresponds to a group of components organized into shards, with each shard containing multiple replicas. Components within a shard are based on a common ClusterComponentSpec template, ensuring that all components in a shard have identical configurations as per the template. This field supports dynamic scaling by facilitating the addition or removal of shards based on the specified number in each ShardingSpec. Note: `shardingSpecs` and `componentSpecs` cannot both be empty; at least one must be defined to configure a cluster. ShardingSpec defines how KubeBlocks manage dynamic provisioned shards. A typical design pattern for distributed databases is to distribute data across multiple shards, with each shard consisting of multiple replicas. Therefore, KubeBlocks supports representing a shard with a Component and dynamically instantiating Components using a template when shards are added. When shards are removed, the corresponding Components are also deleted.
  shardings:
    # Represents the common parent part of all shard names. This identifier is included as part of the Service DNS name and must comply with IANA service naming rules. It is used to generate the names of underlying Components following the pattern `$(shardingSpec.name)-$(ShardID)`. ShardID is a random string that is appended to the Name to generate unique identifiers for each shard. For example, if the sharding specification name is "my-shard" and the ShardID is "abc", the resulting component name would be "my-shard-abc". Note that the name defined in component template(`shardingSpec.template.name`) will be disregarded when generating the component names of the shards. The `shardingSpec.name` field takes precedence.
  - name: shard
    # Specifies the desired number of shards. Users can declare the desired number of shards through this field. KubeBlocks dynamically creates and deletes Components based on the difference between the desired and actual number of shards. KubeBlocks provides lifecycle management for sharding, including: - Executing the postProvision Action defined in the ComponentDefinition when the number of shards increases. This allows for custom actions to be performed after a new shard is provisioned. - Executing the preTerminate Action defined in the ComponentDefinition when the number of shards decreases. This enables custom cleanup or data migration tasks to be executed before a shard is terminated. Resources and data associated with the corresponding Component will also be deleted.
    # The number of shards should be no less than 3
    shards: 3
    # The template for generating Components for shards, where each shard consists of one Component. This field is of type ClusterComponentSpec, which encapsulates all the required details and definitions for creating and managing the Components. KubeBlocks uses this template to generate a set of identical Components or shards. All the generated Components will have the same specifications and definitions as specified in the `template` field. This allows for the creation of multiple Components with consistent configurations, enabling sharding and distribution of workloads across Components.
    template:
      name: falkordb
      componentDef: falkordb-cluster-4
      disableExporter: true
      replicas: 2
      resources:
        limits:
          cpu: '1'
          memory: 1.1Gi
        requests:
          cpu: '1'
          memory: 1.1Gi
      # Specifies the version of the Component service. This field is used to determine the version of the service that is created for the Component. \
      # The serviceVersion is used to determine the version of the falkordb Sharding Cluster kernel. If the serviceVersion is not specified, the default value is the ServiceVersion defined in ComponentDefinition.
      serviceVersion: 4.12.5
      # Component-level services override services defined in referenced ComponentDefinition and expose
      # endpoints that can be accessed by clients
      # This example explicitly override the svc `falkordb-advertised` to use the NodePort
      # This is a per-pod svc.
      services:
      - name: falkordb-advertised
        podService: true
        #  - NodePort
        #  - LoadBalancer
        serviceType: NodePort
      volumeClaimTemplates:
      - name: data
        spec:
          accessModes:
          - ReadWriteOnce
          resources:
            requests:
              storage: 20Gi

```

```bash
kubectl apply -f examples/falkordb/cluster-sharding.yaml
```

You may change the number of shards and replicas in the yaml file.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  shardings:
  - name: shard
    shards: 3  # set the desired number of shards.
    template:
      name: falkordb
      componentDef: falkordb-cluster-4
      replicas: 2 # set the desired number of replicas for each shard.
      serviceVersion: 4.12.5
      # Component-level services override services defined in
      # referenced ComponentDefinition and expose
      # endpoints that can be accessed by clients
      # This example explicitly override the svc `falkordb-advertised` to use the NodePort
      services:
      - name: falkordb-advertised # This is a per-pod svc, and will be used to parse advertised endpoints
        podService: true
        #  - NodePort
        #  - LoadBalancer
        serviceType: NodePort
  ...
```

In this example we demonstrate how to create a FalkorDB cluster with multiple shards, and how to override the service type of the `falkordb-advertised` service to `NodePort`.

The service `falkordb-advertised` is defined in `ComponentDefinition` and will be used to parse the advertised endpoints of the FalkorDB pods.

By default, the service type is `NodePort`. If you want to expose the service to the outside of the cluster, you can override the service type to `NodePort` or `LoadBalancer` depending on your need.

Similarly to add or remove shards, you can update the `shardings` field in the `Cluster` resource.

```yaml
# snippet of cluster.yaml
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
spec:
  shardings:
  - name: shard
    shards: 3 # increase or decrease the number of shards.
    template:
      name: falkordb
      componentDef: falkordb-cluster-4
      replicas: 2 # set the desired number of replicas for each shard.
      serviceVersion: 4.12.5
      stop: false # set to `true` to stop all components
```

#### Follow a primary outside the cluster

A replication cluster can replicate from a primary it doesn't run, such as a
FalkorDB in another Kubernetes cluster, as a warm standby. Set these on the
FalkorDB component's `env`:

| Variable | Meaning |
| --- | --- |
| `REPLICATION_MODE` | `follower` to replicate from the source, `fenced` to follow nothing. |
| `REPLICATION_SOURCE_HOST` | The source primary's address, required for `follower`. Use an address that follows the primary, such as the source's primary Service behind external DNS, so a failover there doesn't strand the follower. |
| `REPLICATION_SOURCE_PORT` | The source's port, `6379` by default. |
| `REPLICATION_SOURCE_USER` | The source's replication user, `kbreplicator` for a source run by this addon. Defaults to this cluster's own. |
| `REPLICATION_SOURCE_PASSWORD` | Its password, from a Secret (`secretKeyRef`). For a source run by this addon, it's the `password` of the source's `<cluster>-falkordb-account-default` Secret, copied over. Without it, the follower uses its own replication password. |

```yaml
# snippet of cluster.yaml
  componentSpecs:
    - name: falkordb
      env:
        - name: REPLICATION_MODE
          value: follower
        - name: REPLICATION_SOURCE_HOST
          value: falkordb-primary.east.example.com
        - name: REPLICATION_SOURCE_USER
          value: kbreplicator
        - name: REPLICATION_SOURCE_PASSWORD
          valueFrom:
            secretKeyRef:
              name: east-falkordb-replication
              key: password
```

In either mode:

- every pod starts as a replica (of the source, or of `fenced.invalid`, which
  never resolves) with `replica-priority 0` and `replica-read-only yes`, so it
  serves reads, refuses writes with `READONLY`, and Sentinel never promotes it
  (an operator still can by hand, see below). A reconfigure that would change
  either is refused;
- the cluster's Sentinels stop monitoring it: each pod that starts asks them to
  `SENTINEL REMOVE` it, since a Sentinel would otherwise point the pods back at
  a local primary. The Sentinel account on each pod also loses `SLAVEOF`, so a
  Sentinel that couldn't be asked can't redirect a pod either;
- a pod that runs as master, once promoted, holds the `primary` role (the
  lowest of them, if two were promoted by hand).
  Otherwise the pod with the lowest ordinal that answers holds it, because
  KubeBlocks needs one to finish provisioning and the primary Service needs an
  endpoint: ordinal 0, or the next pod while ordinal 0 is down. It's a replica
  like the others and takes no writes. Switchover and registering to Sentinel
  do nothing.

A fenced cluster keeps its data, so it is the state to put a former primary in
before deciding what to do with it. Changing the mode or the source restarts
the pods. Setting `REPLICATION_MODE` on a cluster that has a primary isn't
supported yet: fence it. It works in the `replication` and `standalone`
topologies; sharded clusters don't support it.

To give a fenced cluster a primary of its own again, run the
`falkordb-promote` operation, then take `REPLICATION_MODE` and the
`REPLICATION_SOURCE_*` variables away. If the source still runs, fence it
first: its Sentinels know this cluster's pods as replicas of their primary,
and turn a promoted pod back into one whenever they can log in to it. Each
pod of a fenced source asks its Sentinels to forget the source as it starts,
which is best effort. Wait until every source pod has restarted fenced
(`INFO replication` shows `master_host:fenced.invalid`), then check that
`SENTINEL MASTERS` on each of the source's Sentinels lists nothing; run
`SENTINEL REMOVE <source component>` on any that still does.

```yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-promote
spec:
  clusterName: falkordb
  type: Custom
  custom:
    opsDefinitionName: falkordb-promote
    components:
      - componentName: falkordb
```

It runs on the pod that holds the `primary` role and:

1. refuses unless `REPLICATION_MODE` is `fenced`; when another pod already
   runs as master; when a pod answers with an error, such as `NOAUTH`, so its
   role is unknown; when this pod was promoted by hand behind another pod; or
   when a pod still replicates from the source, because it hasn't restarted
   fenced yet and would log in to the promoted pod with the source's account;
   or while a Sentinel other than this cluster's own is logged in to a pod
   (`CLIENT LIST` shows it as `name=sentinel-…`), most likely the source's,
   which would turn the promoted pod back into a replica;
2. reads every pod's replication offset. If another pod received more of the
   old source's stream, this pod replicates from it until it has caught up.
   A fenced replica can't serve a sync, so the pod ahead runs as master for
   that time, with its client writes paused (`CLIENT PAUSE … WRITE`), and
   becomes a replica of this pod straight after it is promoted. A promotion
   that finds the pause may have run out before then fails. The `primary` role can
   move to it for that time; the pause keeps a client that follows the role
   waiting rather than writing to it. A promotion that fails
   points it back at `fenced.invalid`, and leaves it paused, with a warning,
   if that fails; one that is killed in between leaves it a master, which
   the next run refuses until it is pointed back by hand, unless the
   `primary` role has moved to it: then the next run promotes that pod, and
   lifts its pause.
   Offsets are only compared, not replication IDs: a pod restarted fenced
   keeps its offset but gets a new replication ID. So a pod left on another
   history of the source, one cut off while the source failed over, can't be
   told apart, and may be picked for being ahead;
3. runs `REPLICAOF NO ONE` on this pod, points the others at it, and sets
   `replica-priority` back to `100` on every pod;
4. with Sentinels, gives the Sentinel account `SLAVEOF` and `REPLICAOF` back
   and registers this pod with every Sentinel, replacing any other address
   one monitors the cluster at, then checks each one names this pod.

On a cluster without a password the default user gets `REPLICAOF` back
first. If any step fails, the operation puts back what it changed: the
Sentinels it registered forget the cluster, the Sentinel account and the
default user lose `REPLICAOF` again, `replica-priority` goes back to `0`, and
each pod replicates from what it did before, so the cluster stays fenced.
Putting back is best effort: a step that fails there, such as a Sentinel or a
pod that stopped answering, is named in the operation's log with the command
to run by hand. Check the log of a failed promotion, and the pods' `INFO
replication`, before you run it again.

It refuses while a pod doesn't answer: that pod may have received more of the
old source's stream than any pod that does, and it loses that part once it
follows the new primary. Bring the pod back, or, to promote without it and
accept that loss, add the parameter `ALLOW_UNREACHABLE_PODS: "true"`:

```yaml
  custom:
    opsDefinitionName: falkordb-promote
    components:
      - componentName: falkordb
        parameters:
          - name: ALLOW_UNREACHABLE_PODS
            value: "true"
```

A pod left out follows the new primary once it restarts without
`REPLICATION_MODE`. Running it again after it succeeded
changes nothing. Take `REPLICATION_MODE` away soon after: until then a pod
that restarts is fenced again, and the cluster stops taking writes if that
pod is the primary. Once it is gone, each pod that restarts asks the others
and follows the one that runs as master, with or without Sentinels.

Without Sentinels, or when every Sentinel answers and none knows the
primary, a pod that restarts while no other pod answers goes by the role it
last ran in, which the role probe keeps in `/data/.kb_last_role`. A Sentinel
that doesn't answer, or rejects the password, makes the start exit instead.
The primary takes its role back. In a component with more than one pod, a
replica waits about a minute for another pod to answer, then exits and is
restarted, rather than following ordinal 0,
which may hold older data and would take the role once it starts. A pod with
no record of its own, such as one last started by an older release of this
addon, follows ordinal 0 as before.

`REPLICAOF` stays available, so an operator can also promote a pod by hand.
Fence the cluster first: until `REPLICATION_MODE` is taken away, a pod that
restarts goes back to what it says, and a follower would resync from the
source and drop the writes it took. Promote a pod with `REPLICAOF NO ONE`,
then point the other pods at it with `REPLICAOF`; the `primary` role follows
it. Sentinel doesn't monitor it until it is registered again, so nothing fails
it over meanwhile. On a cluster without a password, Sentinel connects as the
default user, so in either mode that user can't run `REPLICAOF` or `SLAVEOF`
either: run `ACL SETUSER default +replicaof +slaveof` on every pod first, the
one you promote and each one you point at it.

With TLS, the follower checks the source's certificate against its own CA, so
both have to share one.

#### Failure detection in a sharded cluster

A shard's primary can be failed over only once the other nodes have not heard
from it on the cluster bus for `cluster-node-timeout`, 30 s by default. FalkorDB can
hold its server thread for many seconds at a time while it builds a large
index, such as a full-text index over a large text property, and each replica
does the same when it replays the build. With a shorter timeout the cluster
takes that busy primary for a dead one and promotes a replica in the middle of
the build. A node that has not heard from a primary for 30 s in all, counting
any time it was busy before a restart as well as the restart itself, suspects
it (`PFAIL`); once a majority of the primaries suspect it, the cluster marks it
failed (`FAIL`) and a replica of it stands for election. A restart took about
12 s in the e2e tests, so a primary that restarts while it is answering is back
in time. A primary that is silent for longer, whether really gone or held by a
build, is failed over a few seconds after it is marked failed, provided a
replica of it is up and a majority of the primaries vote for that replica. A
replica that does not win retries the election; until one wins or the primary
comes back, the primary's slots are unavailable.

The pod's readiness probe allows the same time: a PING that takes several
seconds does not make the pod not ready, and about 30 s without an answer does.
The pod is never restarted for not answering. The probe's window is fixed: with
a larger `cluster-node-timeout`, a busy pod shows not ready after about 30 s
while the cluster still counts it as up, and is ready again once it answers.

A replica is promoted automatically only once it has been in sync with its
primary since its server started. `cluster-replica-validity-factor` is 0, so a
replica stands for election however old its data is, and a new or rebuilt pod
that is still receiving its first full sync would do so too: it would win with
no data, and the old primary would then sync from it and drop its own. Every
server therefore starts with `cluster-replica-no-failover yes`, and the start
script sets it back to the configured value (`no` unless the database sets it)
when the pod is a primary that serves slots or a replica whose
`master_link_status` is `up` and whose replication offset has reached the one
its primary reported after the link came up (the link is up as soon as a
partial resync is accepted, before the missed writes have arrived). Until then the pod logs that it can not be
promoted automatically, and `CONFIG GET cluster-replica-no-failover` reports
`yes`. A replica that restarts while its primary is gone for good is not
promoted either, as it never reaches its primary: promote it by hand with
`CLUSTER FAILOVER TAKEOVER`. A switchover is a manual failover and is not held
back. The guard covers a server's first sync only: once lifted it stays lifted
until the server restarts, so a replica that was in sync, lost its link and is
part-way through a later full resync can still be promoted.

`cluster-node-timeout` is a dynamic parameter. Earlier addon versions set it
to 5 s; to change it on a database that still runs with that (check with
`CONFIG GET cluster-node-timeout`), use a Reconfiguring operation whose
`componentName` is the sharding's name, `shard` in
`examples/falkordb/cluster-sharding.yaml`. It applies the value with
`CONFIG SET` and restarts no pod. It also writes the value into every shard's
`redis.conf`, which each pod reads when it starts, so the value survives a
restart:

```yaml
apiVersion: operations.kubeblocks.io/v1alpha1
kind: OpsRequest
metadata:
  name: falkordb-sharding-node-timeout
  namespace: demo
spec:
  clusterName: falkordb-sharding
  type: Reconfiguring
  # KubeBlocks 1.2.0-alpha.1 never finishes a Reconfiguring operation on a
  # sharding and holds the cluster's other operations behind it; the timeout
  # lets them through (apecloud/kubeblocks#10459).
  timeoutSeconds: 600
  reconfigures:
  - componentName: shard
    parameters:
    - key: cluster-node-timeout
      value: '30000'
```

On that KubeBlocks version the new value may not reach every running server.
Run `CONFIG GET cluster-node-timeout` on every pod of every shard, not one pod
per shard, and `CONFIG SET cluster-node-timeout 30000` on each pod that reports
any other value. `CONFIG SET` alone changes only the running server: without the
Reconfiguring operation a pod that restarts goes back to the value in its
`redis.conf`.

If an index build still holds a primary for longer than the timeout, raise it
for the duration of the build and set it back afterwards.

## Reference

[^1]: Sentinel: <https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/>
[^2]: Grafana Dashboard Store: <https://grafana.com/grafana/dashboards/>
[^3]: Redis Exporter Metrics: <https://github.com/FalkorDB/redis_exporter>
