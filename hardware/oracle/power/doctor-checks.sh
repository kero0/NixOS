# oracle-doctor sources this (services.oracle.doctor.extraChecks), with its ok, warn and fail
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
end=$(cat /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null)
types=$(cat /sys/class/power_supply/BAT0/charge_types 2>/dev/null)
if [ "$end" = 80 ] && [[ "$types" == *"[Custom]"* ]]; then ok "battery capped at 80%"; else warn "battery cap not applied (end=$end types=$types)"; fi

[ -s /etc/secrets/initrd/ssh_host_ed25519_key ] && ok "initrd unlock key present" || fail "initrd unlock key missing, ssh unlock won't work"
[ "$(zfs get -H -o value encryption zroot/crypt/root 2>/dev/null)" = aes-256-gcm ] && [ "$(zfs get -H -o value keystatus zroot/crypt 2>/dev/null)" = available ] && ok "root is encrypted (zfs)" || fail "root isn't on the encrypted dataset"
