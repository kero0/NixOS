# checks everything that's gone wrong (or could) on oracle. exit 1 on any FAIL.
# ORACLE_MODELS / ORACLE_UNITS come from nix
set -u
fails=0
warns=0
ok() { printf 'ok    %s\n' "$*"; }
warn() { printf 'warn  %s\n' "$*"; warns=$((warns + 1)); }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }

# power: the brownout on the dock
power=$(oracle-power 2>/dev/null | head -1)
profile=$(cat /sys/firmware/acpi/platform_profile)
case "$power" in
  *source=barrel*) ok "on the barrel charger, profile $profile" ;;
  *source=*) warn "not on the barrel charger (${power%% *}), profile $profile: gpu limited" ;;
  *) fail "can't tell the power source" ;;
esac
limit=$(nvidia-smi --query-gpu=enforced.power.limit --format=csv,noheader,nounits 2>/dev/null | cut -d. -f1)
if [ -z "$limit" ]; then
  fail "nvidia-smi doesn't see the gpu"
elif [ "$limit" -ge 100 ]; then
  ok "gpu power limit ${limit}W"
else
  warn "gpu power limit ${limit}W (115W on the barrel charger with performance)"
fi
temp=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null)
[ -n "$temp" ] && { [ "$temp" -lt 85 ] && ok "gpu ${temp}C" || warn "gpu ${temp}C"; }

# all of gemma's experts run on the cpu, it gets to ~94C under a long load
for h in /sys/class/hwmon/hwmon*; do
  if [ "$(cat "$h/name")" = coretemp ]; then
    cpu=$(($(cat "$h/temp1_input") / 1000))
    [ "$cpu" -lt 95 ] && ok "cpu package ${cpu}C" || warn "cpu package ${cpu}C, close to its 100C limit"
  fi
done

end=$(cat /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null)
types=$(cat /sys/class/power_supply/BAT0/charge_types 2>/dev/null)
if [ "$end" = 80 ] && [[ "$types" == *"[Custom]"* ]]; then ok "battery capped at 80%"; else warn "battery cap not applied (end=$end types=$types)"; fi

# services
for u in $ORACLE_UNITS; do
  if systemctl is-active -q "$u"; then ok "$u"; else fail "$u is $(systemctl is-active "$u")"; fi
done
failed=$(systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')
[ -z "$failed" ] && ok "no failed units" || fail "failed units: $failed"

# the api answers, and only with the key
code=$(curl -s -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8012/v1/models)
[ "$code" = 401 ] && ok "llama api refuses requests without the key" || fail "llama api without key answered $code"
if [ -r /etc/secrets/llama-api-key ]; then
  code=$(printf 'header = "Authorization: Bearer %s"\n' "$(cat /etc/secrets/llama-api-key)" |
    curl -s -m 10 --config - -o /dev/null -w '%{http_code}' http://127.0.0.1:8012/v1/models)
  [ "$code" = 200 ] && ok "llama api answers with the key" || fail "llama api with key answered $code"
fi
for p in 8020 8021; do
  code=$(curl -s -m 10 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$p/mcp")
  [ "$code" = 401 ] && ok "agent tools on $p need their token" || fail "agent tools on $p answered $code"
done

for m in $ORACLE_MODELS; do
  [ -s "$m" ] && ok "model $(basename "$m")" || warn "model missing: $(basename "$m") (llama-models-download)"
done

# disk, time, unlock
use=$(df --output=pcent / | tail -1 | tr -dc 0-9)
[ "$use" -lt 85 ] && ok "disk ${use}% used" || warn "disk ${use}% used"
[ "$(timedatectl show -p NTPSynchronized --value)" = yes ] && ok "clock synced" || warn "clock not synced"
[ -s /etc/secrets/initrd/ssh_host_ed25519_key ] && ok "initrd unlock key present" || fail "initrd unlock key missing, ssh unlock won't work"
findmnt -n -o SOURCE / | grep -q /dev/mapper/crypted && ok "root is on luks" || fail "root isn't on the luks volume"

printf '\n%d failed, %d warnings\n' "$fails" "$warns"
[ "$fails" = 0 ]
