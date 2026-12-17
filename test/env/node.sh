#!/bin/bash

# iterate $1 number of times
for (( i=1; i<=$1; i++ ))
do
  # generate YAML configuration using heredoc with COUNT variable substitution
  yaml=$(cat <<-END
    apiVersion: v1
    kind: Node
    metadata:
      annotations:
        node.alpha.kubernetes.io/ttl: "0"
        kwok.x-k8s.io/node: fake
      labels:
        beta.kubernetes.io/arch: amd64
        beta.kubernetes.io/os: linux
        kubernetes.io/arch: amd64
        kubernetes.io/hostname: kwok-node-$i
        kubernetes.io/os: linux
        kubernetes.io/role: agent
        node-role.kubernetes.io/agent: ""
        type: kwok
      name: kwok-node-$i
    # spec:
    #   taints: # Avoid scheduling actual running pods to fake Node
    #     - effect: NoSchedule
    #       key: kwok.x-k8s.io/node
    #       value: fake
    status:
      allocatable:
        cpu: 32
        memory: 256Gi
        pods: 110
      capacity:
        cpu: 32
        memory: 256Gi
        pods: 110
      nodeInfo:
        architecture: amd64
        bootID: ""
        containerRuntimeVersion: ""
        kernelVersion: ""
        kubeProxyVersion: fake
        kubeletVersion: fake
        machineID: ""
        operatingSystem: linux
        osImage: ""
        systemUUID: ""
      phase: Running
END
)

  # collect the nodes; they are applied 200 at a time below (one kubectl call per node took minutes for the
  # 1000- and 3000-node clusters of experiment 15)
  batch+="$yaml"$'\n---\n'
  if (( i % 200 == 0 || i == $1 )); then
    echo "$batch" | kubectl apply -f - >/dev/null || exit 1
    echo "    nodes up to kwok-node-$i applied"
    batch=""
  fi
done