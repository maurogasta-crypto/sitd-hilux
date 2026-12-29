#!/bin/bash
# La placa de la Hilux desde la laptop (Lubuntu). En una terminal:
#   bash ~/sitd-hilux/placa/laptop/hilux.sh
# La primera vez prepara lo que falta y necesita internet. En la camioneta, no.
set -e
cd "$(dirname "$0")"
ENTORNO=~/hilux-env
if ! "$ENTORNO/bin/python" -c "import esptool, serial" 2>/dev/null; then
  echo "Preparando la laptop, una sola vez..."
  python3 -m venv "$ENTORNO" || { echo "Falta un paquete. Corré:  sudo apt install python3-venv"; exit 1; }
  "$ENTORNO/bin/pip" install -q "esptool==5.0.2"
fi
exec "$ENTORNO/bin/python" hilux.py "$@"
