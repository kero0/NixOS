# sets the platform profile from the power source: performance only on the
# barrel charger, the dock's usb-c pd (~100W) browns out with the gpu at 115W
set -u
SYS=${ORACLE_SYSFS:-/sys}
ps=$SYS/class/power_supply
profile=$SYS/firmware/acpi/platform_profile

# no ucsi nodes means we can't tell the dock from the barrel (the driver
# already times out at boot sometimes), so that counts as limited too
source=unknown
for p in "$ps"/ucsi-source-psy-*; do
  [ -e "$p/online" ] || continue
  [ "$source" = unknown ] && source=barrel
  [ "$(cat "$p/online")" = 1 ] && source=usb-c
done
if [ ! -e "$ps/AC/online" ] || [ "$(cat "$ps/AC/online")" != 1 ]; then
  source=battery
fi

want=balanced
[ "$source" = barrel ] && want=performance
have=$(cat "$profile")

echo "source=$source profile=$have want=$want"
[ "$have" = "$want" ] && exit 0
echo "$want" > "$profile"
echo "switched $have -> $want ($source)"

# optional push, same credstore token the agent uses
token=${CREDENTIALS_DIRECTORY:-/nonexistent}/ntfy-token
if [ -s "$token" ] && [ -n "${NTFY_URL:-}" ]; then
  if [ "$want" = performance ]; then msg="on the barrel charger again, gpu back to full power"; else msg="on $source power, gpu limited to stay up. plug in the 240W charger"; fi
  # the token goes through stdin, not curl's argv (that's in /proc for anyone)
  printf 'header = "Authorization: Bearer %s"\n' "$(cat "$token")" |
    curl -s -m 10 --config - -H "Title: oracle power" -d "$msg" "$NTFY_URL/${NTFY_TOPIC:-oracle}" >/dev/null || true
fi
