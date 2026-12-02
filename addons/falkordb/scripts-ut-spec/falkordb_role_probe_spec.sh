# shellcheck shell=bash
# shellcheck disable=SC2034

Describe "FalkorDB Role Probe Script Tests"
  Include ../scripts/falkordb-role-probe.sh

  cleanup() {
    unset REPLICATION_MODE REDIS_POD_NAME_LIST CURRENT_POD_NAME ANNOUNCE_HOSTNAME_OVERRIDE
  }
  After 'cleanup'

  Describe "probe_role() with REPLICATION_MODE"
    It "gives the primary role to the pod with the lowest ordinal"
      REPLICATION_MODE="follower"
      REDIS_POD_NAME_LIST="graph-falkordb-10,graph-falkordb-2,graph-falkordb-1"
      CURRENT_POD_NAME="graph-falkordb-1"
      When call probe_role
      The status should be success
      The stdout should eq "primary"
    End

    It "reports every other pod as a secondary"
      REPLICATION_MODE="fenced"
      REDIS_POD_NAME_LIST="graph-falkordb-0,graph-falkordb-1,graph-falkordb-2"
      CURRENT_POD_NAME="graph-falkordb-2"
      When call probe_role
      The status should be success
      The stdout should eq "secondary"
    End

    It "takes ordinal 0 when the pod list is not there"
      REPLICATION_MODE="follower"
      CURRENT_POD_NAME="graph-falkordb-0"
      When call probe_role
      The status should be success
      The stdout should eq "primary"
    End
  End

  Describe "probe_role() without REPLICATION_MODE"
    It "asks dbctl, with the announced hostname as this pod's name"
      ANNOUNCE_HOSTNAME_OVERRIDE='$(POD_NAME).east.example.com'
      CURRENT_POD_NAME="graph-falkordb-0"
      # exec replaces the shell, so run it in one and print what dbctl would get
      exec() { echo "$* KB_POD_FQDN=$KB_POD_FQDN"; }
      When call probe_role
      The stdout should eq "/tools/dbctl redis getrole KB_POD_FQDN=graph-falkordb-0.east.example.com"
    End
  End
End
