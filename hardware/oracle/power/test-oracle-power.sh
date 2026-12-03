# runs oracle-power.sh against fake sysfs trees: test-oracle-power.sh <script>
set -u
script=$1
fails=0

case_() { # name, ac, ucsi1, ucsi2, start profile, expected profile
  root=$(mktemp -d)
  mkdir -p "$root/class/power_supply/AC" "$root/firmware/acpi"
  [ "$2" != none ] && echo "$2" > "$root/class/power_supply/AC/online"
  for i in 1 2; do
    v=$3; [ $i = 2 ] && v=$4
    [ "$v" = none ] && continue
    mkdir -p "$root/class/power_supply/ucsi-source-psy-USBC000:00$i"
    echo "$v" > "$root/class/power_supply/ucsi-source-psy-USBC000:00$i/online"
  done
  echo "$5" > "$root/firmware/acpi/platform_profile"
  ORACLE_SYSFS=$root bash "$script" >/dev/null
  got=$(cat "$root/firmware/acpi/platform_profile")
  if [ "$got" = "$6" ]; then echo "ok   $1"; else echo "FAIL $1: got $got, want $6"; fails=$((fails + 1)); fi
  rm -rf "$root"
}

case_ "barrel charger -> performance" 1 0 0 balanced performance
case_ "dock usb-c pd -> balanced" 1 1 0 performance balanced
case_ "dock on the second port -> balanced" 1 0 1 performance balanced
case_ "battery only -> balanced" 0 0 0 performance balanced
case_ "no AC node at all -> balanced" none none none performance balanced
case_ "already right, left alone" 1 0 0 performance performance
case_ "no ucsi nodes (driver missing), on mains -> balanced, can't tell" 1 none none performance balanced

echo "$fails failed"
exit $fails
