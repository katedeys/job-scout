#!/bin/bash
# Family VPN / Telegram proxy watchdog for the server (cron, every 10 min).
# Checks that xray (VLESS-Reality :443), mtg (MTProto :8443) and caddy (cover site :9443)
# are up and answer TLS from the outside address; restarts a broken one and writes to the bot.
# Alerts once per incident and once on recovery; warns when the certificate has <14 days left.
cd "$HOME/job scout" || exit 1
source secrets/telegram.env
IP=5.222.95.133; D=5-222-95-133.sslip.io; STATE=$HOME/.vpn_watchdog; mkdir -p "$STATE"

say() { curl -s -m 20 -K <(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TELEGRAM_BOT_TOKEN") \
  --data-urlencode "chat_id=$TELEGRAM_CHAT_ID" --data-urlencode "text=$1" >/dev/null; }
tls_ok() { echo | timeout 10 openssl s_client -connect "$IP:$1" -servername "$D" 2>/dev/null | grep -q "CN *= *$D"; }

check() { # name service port label
  if systemctl is-active -q "$2" && tls_ok "$3"; then
    [ -f "$STATE/$1" ] && { rm -f "$STATE/$1"; say "✅ $4 снова работает"; }
    return
  fi
  sudo -n systemctl restart "$2"; sleep 5
  if systemctl is-active -q "$2" && tls_ok "$3"; then say "♻️ $4 падал, перезапустила — работает"
  elif [ ! -f "$STATE/$1" ]; then touch "$STATE/$1"; say "🚨 $4 не работает даже после перезапуска. Нужно посмотреть сервер."; fi
}
check site caddy 9443 "Сайт-маскировка"
check vpn xray 443 "VPN (VLESS)"
check proxy mtg 8443 "Telegram-прокси"

days=$(( ( $(date -d "$(echo | openssl s_client -connect 127.0.0.1:9443 -servername $D 2>/dev/null | openssl x509 -noout -enddate | cut -d= -f2)" +%s) - $(date +%s) ) / 86400 ))
if [ "$days" -lt 14 ] && [ ! -f "$STATE/cert-$(date +%F)" ]; then touch "$STATE/cert-$(date +%F)"; say "⚠️ Сертификат VPN-сайта истекает через $days дн., Caddy его не продлил"; fi
