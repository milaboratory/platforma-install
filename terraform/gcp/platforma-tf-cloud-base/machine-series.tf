# =============================================================================
# Machine series: the disk types and the CPU architecture of each series
# =============================================================================
# node-pools.tf selects the boot disk type of a node group by its series.
# checks.tf refuses Arm series for the job nodes and a scratch disk type that
# a series does not support.
# =============================================================================

locals {
  # The machine series is the first part of a machine type, for example "n4"
  # of "n4-standard-4". Source of the disk lists:
  # https://cloud.google.com/compute/docs/disks/hyperdisks
  # - hyperdisk_only_series: series that support only Hyperdisk, no Persistent
  #   Disk. Their boot disk must be hyperdisk-balanced.
  # - hyperdisk_series: series that support Hyperdisk Balanced.
  # - pd_series: series that support Persistent Disk (pd-ssd, pd-balanced).
  # - arm_series: Arm series. The job nodes must be amd64 (checks.tf).
  hyperdisk_only_series = ["n4", "n4a", "n4d", "c4", "c4a", "c4d", "x4", "m4", "h4d", "a4", "a4x", "g4"]
  hyperdisk_series      = concat(local.hyperdisk_only_series, ["c3", "c3d", "h3", "m1", "m2", "m3", "z3", "a3"])
  pd_series             = ["e2", "n1", "n2", "n2d", "c2", "c2d", "c3", "c3d", "t2d", "t2a", "m1", "m2", "m3", "a2", "a3", "g2", "z3", "h3"]
  arm_series            = ["t2a", "c4a", "n4a", "a4x"]
}
