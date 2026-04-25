# kernel-zfs-manager

A script that verifies that the kernel package and the zfs-kmp available in OpenSUSE SlowRoll repos match each other's versions

Installs if versions matches

Locks packages in case a zypper dup might upgrade to non-matching versions in the future
