#!/usr/bin/env bash
set -euo pipefail

runtime_version=$(k3s crictl version | awk '$1 == "RuntimeVersion:" {print $2}')
if [[ $runtime_version != v2.3.7-k3s1 ]]; then
  echo "This profile is for containerd v2.3.7-k3s1. Detected: $runtime_version" >&2
  exit 1
fi

# The default profile is already loaded on a running K3s node. Replace it in
# place so containers keep their confinement and receive the fix immediately.
profile=/etc/apparmor.d/cri-containerd.apparmor.d
candidate=$(mktemp "${profile%/*}/.cri-containerd.XXXXXXXX")
trap 'rm -f -- "$candidate"' EXIT

# The packaged profile grants this permission when containerd finds RootlessKit.
rootlesskit_rule=
if [[ -x /usr/bin/rootlesskit ]]; then
  rootlesskit_rule='  signal (receive) peer=/usr/bin/rootlesskit,'
fi

cat > "$candidate" <<EOF
# SPDX-License-Identifier: Apache-2.0
# Copyright The docker Authors, The Moby Authors and The containerd Authors.
# k3s-io/containerd v2.3.7-k3s1 with containerd/containerd#14487.
abi <abi/3.0>,
#include <tunables/global>

profile cri-containerd.apparmor.d flags=(attach_disconnected,mediate_deleted) {
  #include <abstractions/base>

  network,
  capability,
  file,
  umount,
  # Host (privileged) processes may send signals to container processes.
  signal (receive) peer=unconfined,
  # runc may send signals to container processes.
  signal (receive) peer=runc,
  # crun may send signals to container processes.
  signal (receive) peer=crun,
  # Container processes may send signals amongst themselves.
  signal (send,receive) peer=cri-containerd.apparmor.d,
  signal (send,receive) peer=cri-containerd.apparmor.d//&unconfined,
${rootlesskit_rule}

  deny @{PROC}/* w,   # deny write for all files directly in /proc (not in a subdir)
  # deny write to files not in /proc/<number>/** or /proc/sys/**
  deny @{PROC}/{[^1-9/],[^1-9/][^0-9/],[^1-9s/][^0-9y/][^0-9s/],[^1-9/][^0-9/][^0-9/][^0-9/]*}/** w,
  deny @{PROC}/sys/[^k]** w,  # deny /proc/sys except /proc/sys/k* (effectively /proc/sys/kernel)
  deny @{PROC}/sys/kernel/{?,??,[^s][^h][^m]**} w,  # deny everything except shm* in /proc/sys/kernel/
  deny @{PROC}/sysrq-trigger rwklx,
  deny @{PROC}/kcore rwklx,

  deny mount,

  deny /sys/[^f]*/** wklx,
  deny /sys/f[^s]*/** wklx,
  deny /sys/fs/[^c]*/** wklx,
  deny /sys/fs/c[^g]*/** wklx,
  deny /sys/fs/cg[^r]*/** wklx,
  deny /sys/firmware/** rwklx,
  deny /sys/devices/virtual/powercap/** rwklx,
  deny /sys/kernel/security/** rwklx,

  # allow processes within the container to trace each other,
  # provided all other LSM and yama setting allow it.
  ptrace (trace,tracedby,read,readby) peer=cri-containerd.apparmor.d,
  ptrace (trace,tracedby,read,readby) peer=cri-containerd.apparmor.d//&unconfined,
}
EOF

chmod 0644 "$candidate"
apparmor_parser -r -K < "$candidate"
mv -fT -- "$candidate" "$profile"
