#!/usr/bin/env bash
set -euo pipefail

ZABBIX_SERVER_IP="100.100.207.70"
ZABBIX_MAJOR="7.0"
HOSTNAME_VAL="$(hostname -s)"

echo "Atualizando pacotes e instalando repositório Zabbix ${ZABBIX_MAJOR}..."
sudo apt-get update -y
sudo apt-get install -y wget ca-certificates

if [[ ! -f /etc/os-release ]]; then
  echo "Não foi possível identificar a versão do sistema operacional." >&2
  exit 1
fi

UBUNTU_VER="$(. /etc/os-release && echo "${VERSION_ID}")"
if [[ "${ID:-}" != "ubuntu" ]]; then
  echo "Este script foi preparado para Ubuntu. Sistema identificado: ${ID:-desconhecido}" >&2
  exit 1
fi

DEB_URL="https://repo.zabbix.com/zabbix/${ZABBIX_MAJOR}/ubuntu/pool/main/z/zabbix-release/zabbix-release_latest_${ZABBIX_MAJOR}+ubuntu${UBUNTU_VER}_all.deb"

echo "Baixando pacote do repositório Zabbix para Ubuntu ${UBUNTU_VER}..."
wget -q -O /tmp/zabbix-release.deb "${DEB_URL}"
sudo dpkg -i /tmp/zabbix-release.deb
sudo apt-get update -y

echo "Instalando zabbix-agent2..."
sudo apt-get install -y zabbix-agent2

echo "Configurando /etc/zabbix/zabbix_agent2.conf..."
sudo tee /etc/zabbix/zabbix_agent2.conf >/dev/null <<EOF
PidFile=/run/zabbix/zabbix_agent2.pid
LogFile=/var/log/zabbix/zabbix_agent2.log
LogFileSize=0

Server=${ZABBIX_SERVER_IP}
ServerActive=${ZABBIX_SERVER_IP}
Hostname=${HOSTNAME_VAL}

Include=/etc/zabbix/zabbix_agent2.d/*.conf
ControlSocket=/run/zabbix/agent.sock
EOF

sudo systemctl enable --now zabbix-agent2
sudo systemctl restart zabbix-agent2

echo "Pronto. Agente configurado para ${ZABBIX_SERVER_IP} com Hostname=${HOSTNAME_VAL}"
