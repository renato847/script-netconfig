#!/usr/bin/env bash
# Configuracao de roteador de sub-redes de loja via Tailscale - V2
set -Eeuo pipefail
VERSION="2.0.0"
NETPLAN_DIR="/etc/netplan"
SYSCTL_FILE="/etc/sysctl.d/99-tailscale-router.conf"
BACKUP_DIR="/root/netconfig-v2-backup-$(date +%Y%m%d-%H%M%S)"
red(){ printf '\033[0;31m%s\033[0m\n' "$*"; }
green(){ printf '\033[0;32m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[0;33m%s\033[0m\n' "$*"; }
die(){ red "ERRO: $*"; exit 1; }
[[ $EUID -eq 0 ]] || die "Execute com sudo: sudo bash $0"
for cmd in ip python3 netplan tailscale; do command -v "$cmd" >/dev/null 2>&1 || die "Comando '$cmd' nao encontrado."; done
systemctl is-active --quiet tailscaled || die "O servico tailscaled nao esta ativo."
tailscale status >/dev/null 2>&1 || die "O Tailscale nao esta conectado/autenticado."
if ! python3 -c 'import yaml' >/dev/null 2>&1; then
  yellow "Instalando python3-yaml..."
  apt-get update
  apt-get install -y python3-yaml
fi
DEFAULT_IF="$(ip -4 route show default | awk 'NR==1 {for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')"
echo
echo "======================================================"
echo " CONFIGURACAO DE REDE DA LOJA - V${VERSION}"
echo " Duas redes Tailscale com mascaras independentes"
echo "======================================================"
echo "Interface principal protegida (internet): ${DEFAULT_IF:-nao identificada}"
echo
echo "Selecione a interface USB ligada a rede da loja:"
mapfile -t IFACES < <(ip -o link show | awk -F': ' '$2 != "lo" {sub(/@.*/, "", $2); print $2}' | grep -Ev '^(tailscale|docker|br-|veth|virbr|tun|tap|wg)' || true)
(( ${#IFACES[@]} > 0 )) || die "Nenhuma interface de rede encontrada."
for i in "${!IFACES[@]}"; do
  n=$((i+1))
  if [[ "${IFACES[$i]}" == "$DEFAULT_IF" ]]; then
    printf "  %d) %s [INTERNET - PROTEGIDA]\n" "$n" "${IFACES[$i]}"
  else
    printf "  %d) %s\n" "$n" "${IFACES[$i]}"
  fi
done
read -rp "Numero da interface USB: " N
[[ "$N" =~ ^[0-9]+$ ]] && ((N>=1 && N<=${#IFACES[@]})) || die "Opcao de interface invalida."
IFACE="${IFACES[$((N-1))]}"
[[ "$IFACE" != "$DEFAULT_IF" ]] || die "A interface principal da internet nao pode ser selecionada."
echo
read -rp "IP fixo desta maquina (ex.: 10.98.174.33): " HOST_IP
read -rp "Prefixo da primeira rede [25 ou 26] (ex.: 25): " PREFIX
[[ "$PREFIX" =~ ^(25|26)$ ]] || die "Prefixo deve ser 25 ou 26."
read -rp "Gateway da rede [padrao: final .126]: " GW
if [[ -z "$GW" ]]; then
  IFS='.' read -r A B C D <<< "$HOST_IP"
  GW="${A}.${B}.${C}.126"
fi
read -rp "Segunda rede/CIDR (ex.: 10.98.174.192/26): " SECOND_CIDR
[[ -n "$SECOND_CIDR" ]] || die "A segunda rede e obrigatoria."
PRIMARY_CIDR="$(python3 - "$HOST_IP" "$PREFIX" "$GW" "$SECOND_CIDR" <<'PY'
import ipaddress, sys
host, prefix, gateway, second = sys.argv[1:]
try:
    iface = ipaddress.ip_interface(f"{host}/{prefix}")
    primary = iface.network
    gw = ipaddress.ip_address(gateway)
    second_net = ipaddress.ip_network(second, strict=True)
    if iface.ip in (primary.network_address, primary.broadcast_address):
        raise ValueError("IP da maquina nao e utilizavel nessa rede.")
    if gw not in primary or gw in (primary.network_address, primary.broadcast_address):
        raise ValueError(f"Gateway {gw} precisa ser valido dentro da primeira rede {primary}.")
    if primary.overlaps(second_net):
        raise ValueError("A segunda rede se sobrepoe a primeira.")
    print(primary)
except Exception as e:
    print(f"Validacao: {e}", file=sys.stderr)
    sys.exit(1)
PY
)" || die "Dados de rede invalidos."
HOST_CIDR="${HOST_IP}/${PREFIX}"
echo
echo "RESUMO DA CONFIGURACAO:"
echo "  Interface USB : $IFACE"
echo "  IP da maquina : $HOST_CIDR"
echo "  Primeira rede : $PRIMARY_CIDR"
echo "  Gateway       : $GW"
echo "  Segunda rede  : $SECOND_CIDR"
echo "  Internet      : permanece pela interface $DEFAULT_IF"
echo "  Tailscale     : anunciara as duas redes"
echo
read -rp "Confirma esses dados? [s/N]: " CONFIRM
CONFIRM="${CONFIRM,,}"
[[ "$CONFIRM" == "s" || "$CONFIRM" == "sim" || "$CONFIRM" == "y" || "$CONFIRM" == "yes" ]] || die "Cancelado sem alterar a configuracao."
mkdir -p "$BACKUP_DIR"
cp -a "$NETPLAN_DIR" "$BACKUP_DIR/netplan"
[[ -f "$SYSCTL_FILE" ]] && cp -a "$SYSCTL_FILE" "$BACKUP_DIR/" || true
TARGET_YAML="$(grep -lE "^[[:space:]]{4}${IFACE}:" "$NETPLAN_DIR"/*.yaml "$NETPLAN_DIR"/*.yml 2>/dev/null | head -n1 || true)"
[[ -n "$TARGET_YAML" ]] || TARGET_YAML="$NETPLAN_DIR/99-netconfig-v2.yaml"
python3 - "$TARGET_YAML" "$IFACE" "$HOST_CIDR" "$SECOND_CIDR" "$GW" <<'PY'
import sys, os, yaml
path, iface, host_cidr, second, gateway = sys.argv[1:]
data = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        data = yaml.safe_load(f) or {}
network = data.setdefault("network", {})
network.setdefault("version", 2)
ethernets = network.setdefault("ethernets", {})
cfg = ethernets.setdefault(iface, {})
cfg["dhcp4"] = False
cfg["dhcp6"] = False
cfg["addresses"] = [host_cidr]
routes = [r for r in cfg.get("routes", []) if r.get("to") != second]
routes.append({"to": second, "via": gateway, "metric": 100})
cfg["routes"] = routes
with open(path, "w", encoding="utf-8") as f:
    yaml.safe_dump(data, f, sort_keys=False, default_flow_style=False)
os.chmod(path, 0o600)
PY
cat > "$SYSCTL_FILE" <<'EOF'
net.ipv4.ip_forward=1
EOF
sysctl --system >/dev/null
if ! netplan generate; then
  red "Netplan invalido. Restaurando arquivos anteriores..."
  rm -rf "$NETPLAN_DIR"
  cp -a "$BACKUP_DIR/netplan" "$NETPLAN_DIR"
  if [[ -f "$BACKUP_DIR/$(basename "$SYSCTL_FILE")" ]]; then cp -a "$BACKUP_DIR/$(basename "$SYSCTL_FILE")" "$SYSCTL_FILE"; else rm -f "$SYSCTL_FILE"; fi
  netplan generate || true
  die "Configuracao restaurada. Nada foi aplicado."
fi
echo
yellow "O teste do Netplan pode interromper temporariamente o SSH."
read -rp "Aplicar com netplan try (rollback automatico em 60s)? [s/N]: " APPLY
APPLY="${APPLY,,}"
[[ "$APPLY" == "s" || "$APPLY" == "sim" || "$APPLY" == "y" || "$APPLY" == "yes" ]] || die "Aplicacao cancelada. Backup: $BACKUP_DIR"
if ! netplan try --timeout 60; then die "Netplan nao confirmado. Confira a conexao e o backup em $BACKUP_DIR."; fi
ip route replace "$SECOND_CIDR" via "$GW" dev "$IFACE" metric 100
tailscale set --advertise-routes="${PRIMARY_CIDR},${SECOND_CIDR}"
echo
green "CONFIGURACAO V2 CONCLUIDA."
echo "Rede 1 anunciada: $PRIMARY_CIDR"
echo "Rede 2 anunciada: $SECOND_CIDR"
echo "Rota para rede 2: via $GW dev $IFACE"
echo "Backup: $BACKUP_DIR"
yellow "No painel Admin do Tailscale, aprove as duas rotas anunciadas."
yellow "Confirme que o gateway $GW possui rota para $SECOND_CIDR."
echo
echo "Verificacoes: ip -4 addr; ip route; tailscale status"
