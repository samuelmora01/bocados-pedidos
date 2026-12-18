#!/bin/bash
# Bocados en línea: servidor + túnel gratuito de Cloudflare, siempre encendidos.
#
#   bash scripts/en_linea.sh            instala el arranque automático (al prender el equipo) y lo inicia
#   bash scripts/en_linea.sh detener    lo detiene y quita el arranque automático
#   bash scripts/en_linea.sh estado     muestra la dirección de internet actual
#
# - La app de los celulares encuentra el servidor sola: en el wifi del local lo busca en la red y, por internet,
#   lee la dirección vigente que este script publica en ntfy.sh (tema en data/tema_ntfy.txt). No se pide clave.
# - La dirección de internet (https://….trycloudflare.com) cambia si el túnel se reinicia; la app se entera sola.
set -u
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
DATOS="$RAIZ/data"
LOGS="$DATOS/logs"
mkdir -p "$LOGS"
export PATH="/usr/local/bin:/opt/homebrew/bin:/Library/Frameworks/Python.framework/Versions/3.13/bin:/usr/bin:/bin:/usr/sbin:/sbin"
TEMA="$(tr -d '[:space:]' < "$DATOS/tema_ntfy.txt")"
AGENTE="$HOME/Library/LaunchAgents/co.bocadossf.servidor.plist"

vivo() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }

iniciar_servidor() {
  cd "$RAIZ/backend" || exit 1
  # caffeinate: el equipo no se duerme mientras Bocados está encendido
  caffeinate -is python3 -m uvicorn app.main:app --host 0.0.0.0 --port 8000 --log-level warning >> "$LOGS/servidor.log" 2>&1 &
  echo $! > "$LOGS/servidor.pid"
}

iniciar_tunel() {
  : > "$LOGS/tunel.log"
  cloudflared tunnel --no-autoupdate --url http://localhost:8000 >> "$LOGS/tunel.log" 2>&1 &
  echo $! > "$LOGS/tunel.pid"
}

publicar() {  # deja la dirección vigente donde la app la busca
  curl -s -m 15 -H "Title: Bocados" -d "$1" "https://ntfy.sh/$TEMA" > /dev/null && date +%s > "$LOGS/publicado"
}

servicio() {  # vigila y reinicia lo que se caiga (lo corre el arranque automático)
  local url="" ultima=0
  while true; do
    vivo "$LOGS/servidor.pid" || { iniciar_servidor; sleep 5; }
    vivo "$LOGS/tunel.pid" || { iniciar_tunel; url=""; sleep 8; }
    local nueva
    nueva="$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' "$LOGS/tunel.log" | tail -1)"
    if [ -n "$nueva" ]; then
      # Publicar al cambiar y cada 3 horas (los avisos de ntfy duran 12 h)
      if [ "$nueva" != "$url" ] || [ $(( $(date +%s) - ultima )) -gt 10800 ]; then
        publicar "$nueva" && { url="$nueva"; ultima=$(date +%s); echo "$url" > "$DATOS/direccion_internet.txt"; }
      fi
    fi
    sleep 30
  done
}

detener() {
  launchctl unload "$AGENTE" 2>/dev/null
  rm -f "$AGENTE"
  for p in servicio tunel servidor; do vivo "$LOGS/$p.pid" && kill "$(cat "$LOGS/$p.pid")" 2>/dev/null; rm -f "$LOGS/$p.pid"; done
  pkill -f "uvicorn app.main:app --host 0.0.0.0 --port 8000" 2>/dev/null
  pkill -f "cloudflared tunnel --no-autoupdate --url http://localhost:8000" 2>/dev/null
}

estado() {
  IP="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null)"
  echo
  echo "  Bocados está en línea"
  echo "  - Por internet:      $(cat "$DATOS/direccion_internet.txt" 2>/dev/null)"
  echo "  - En el wifi local:  http://$IP:8000"
  echo "  - App Android:       http://$IP:8000/descargas/bocados.apk"
  echo "  La app se conecta sola; no hace falta escribir direcciones ni clave."
  echo
}

case "${1:-}" in
  servicio) echo $$ > "$LOGS/servicio.pid"; servicio ;;
  detener) detener; echo "Bocados detenido." ;;
  estado) estado ;;
  *)
    detener
    mkdir -p "$(dirname "$AGENTE")"
    cat > "$AGENTE" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>co.bocadossf.servidor</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$RAIZ/scripts/en_linea.sh</string><string>servicio</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$LOGS/servicio.log</string>
  <key>StandardErrorPath</key><string>$LOGS/servicio.log</string>
</dict></plist>
PLIST
    launchctl load "$AGENTE"
    rm -f "$DATOS/direccion_internet.txt"
    for _ in $(seq 1 60); do [ -s "$DATOS/direccion_internet.txt" ] && break; sleep 1; done
    estado
    ;;
esac
