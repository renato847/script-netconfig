#!/usr/bin/env bash
# Configuração padrão de subnet router para lojas: duas redes /26 via Tailscale.
# Autor: Renato / script-netconfig
set -Eeuo pipefail

VERSION="1.1.1"
NETPLAN_DIR="/etc/netplan"
SYSCTL_FILE="/etc/sysctl.d/99-tailscale-router.conf"
BACKUP_DIR="/root/netconfig-backup-$(date +%Y%m%d-%H%M%S)"

red()   { printf '\033[0;31m%s\033[0m\n' "$*"; }
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[0;33m%s\033[0m\n' "$*"; }
die()   { red "ERRO: $*"; exit 1; }

[[ $EUID -eq 0 ]] || die "Execute como root: sudo bash $0"
command -v ip >/dev/null || die "Comando ip não encontrado."
command -v python3 >/dev/null || die "Python 3 não encontrado."
command -v netplan >/dev/null || die "Netplan não encontrado. Este script foi preparado para Ubuntu Server com Netplan."
command -v tailscale >/dev/null || die "Tailscale não está instalado. Instale e conecte o Tailscale antes de executar."

if ! python3 -c 'import yaml' >/dev/null 2>&1; then
  yellow "Instalando o suporte YAML necessário (python3-yaml)..."
  apt-get update
  apt-get install -y python3-yaml
fi

systemctl is-active --quiet tailscaled || die "O serviço tailscaled não está ativo. Conecte o Tailscale primeiro."
tailscale status >/dev/null 2>&1 || die "O Tailscale não está conectado/autenticado."

echo
echo "======================================================"
echo " CONFIGURAÇÃO DE REDE DA LOJA - v${VERSION}"
echo " Sempre configura DUAS redes /26 para acesso Tailscale"
echo "======================================================"
DEFAULT_IF="$(ip -4 route show default | awk 'NR==1 {for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')"

echo
echo "Selecione a interface USB ligada à rede da loja:"
mapfile -t IFACES < <(ip -o link show | awk -F': ' '$2 != "lo" {sub(/@.*/, "", $2); print $2}')
((${#IFACES[@]} > 0)) || die "Nenhuma interface de rede encontrada."
for i in "${!IFACES[@]}"; do
  NUM=$((i + 1))
  if [[ "${IFACES[$i]}" == "$DEFAULT_IF" ]]; then
    printf "  %d) %s  [INTERNET - NÃO SELECIONE]\n" "$NUM" "${IFACES[$i]}"
  else
    printf "  %d) %s\n" "$NUM" "${IFACES[$i]}"
  fi
done
echo
read -rp "Digite o número da interface da loja: " IFACE_NUM
[[ "$IFACE_NUM" =~ ^[0-9]+$ ]] || die "Opção inválida. Digite o número mostrado no menu."
(( IFACE_NUM >= 1 && IFACE_NUM <= ${#IFACES[@]} )) || die "Número fora da lista."
IFACE="${IFACES[$((IFACE_NUM - 1))]}"

if [[ "$IFACE" == "$DEFAULT_IF" ]]; then
  die "Essa é a interface da internet/SSH. Execute novamente e escolha a placa USB da loja."
fi
echo "Interface selecionada: $IFACE"

read -rp "IP fixo desta máquina na primeira rede (ex.: 10.102.205.84): " HOST_IP
[[ -n "$HOST_IP" ]] || die "IP não informado."

PRIMARY_CIDR="$(python3 - "$HOST_IP" <<'PY'
import ipaddress, sys
try:
    ip = ipaddress.ip_interface(sys.argv[1] + "/26")
    if ip.ip.is_unspecified or ip.ip.is_loopback or ip.ip.is_multicast:
        raise ValueError("IP não utilizável")
    print(ip.network)
except Exception as e:
    print(f"ERRO: {e}", file=sys.stderr)
    sys.exit(1)
PY
)" || die "IP inválido."
HOST_CIDR="${HOST_IP}/26"

IFS='.' read -r A B C D <<< "$HOST_IP"
DEFAULT_SECOND="${A}.${B}.${C}.192/26"
DEFAULT_NH="${A}.${B}.${C}.126"

# Padrão fixo das lojas: segunda rede .192/26 e próximo salto .126.
# Esses valores são calculados automaticamente a partir do IP informado.
SECOND_CIDR="$DEFAULT_SECOND"
NEXT_HOP="$DEFAULT_NH"

echo
echo "Segunda rede e gateway definidos automaticamente:"
echo "  Segunda rede : $SECOND_CIDR"
echo "  Próximo salto: $NEXT_HOP"

python3 - "$PRIMARY_CIDR" "$SECOND_CIDR" "$NEXT_HOP" "$HOST_IP" <<'PY'
import ipaddress, sys
primary, second, hop, host = sys.argv[1:]
try:
    p = ipaddress.ip_network(primary, strict=True)
    s = ipaddress.ip_network(second, strict=True)
    h = ipaddress.ip_address(hop)
    ipaddress.ip_address(host)
    if p.prefixlen != 26 or s.prefixlen != 26:
        raise ValueError("As duas redes precisam usar máscara /26.")
    if p.overlaps(s):
        raise ValueError("A primeira e a segunda rede não podem se sobrepor.")
    if h not in p:
        raise ValueError(f"O próximo salto {h} precisa estar dentro da primeira rede {p}.")
    if ipaddress.ip_address(host) not in p:
        raise ValueError("O IP desta máquina não pertence à primeira rede calculada.")
except Exception as e:
    print(f"ERRO de validação: {e}", file=sys.stderr)
    sys.exit(1)
PY

echo
echo "RESUMO — confira antes de aplicar:"
echo "  Interface da loja : $IFACE"
echo "  IP deste Ubuntu   : $HOST_CIDR"
echo "  Primeira rede     : $PRIMARY_CIDR"
echo "  Segunda rede      : $SECOND_CIDR"
echo "  Rota via          : $NEXT_HOP"
echo "  Internet          : preservada pela interface $DEFAULT_IF"
echo
read -rp "Confirma as configurações? [s/N]: " CONFIRM
CONFIRM="${CONFIRM,,}"
[[ "$CONFIRM" == "s" || "$CONFIRM" == "sim" || "$CONFIRM" == "y" || "$CONFIRM" == "yes" ]] || die "Operação cancelada sem alterações."

mkdir -p "$BACKUP_DIR"
cp -a "$NETPLAN_DIR" "$BACKUP_DIR/netplan"
[[ -f "$SYSCTL_FILE" ]] && cp -a "$SYSCTL_FILE" "$BACKUP_DIR/" || true
echo "Backup salvo em: $BACKUP_DIR"

TARGET_YAML="$(grep -lE "^[[:space:]]{4}${IFACE}:" "$NETPLAN_DIR"/*.yaml "$NETPLAN_DIR"/*.yml 2>/dev/null | head -n1 || true)"
[[ -n "$TARGET_YAML" ]] || TARGET_YAML="$NETPLAN_DIR/99-netconfig-router.yaml"

python3 - "$TARGET_YAML" "$IFACE" "$HOST_CIDR" "$SECOND_CIDR" "$NEXT_HOP" <<'PY'
import sys, os, yaml
path, iface, host_cidr, second, hop = sys.argv[1:]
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
cfg["routes"] = [{"to": second, "via": hop, "metric": 100}]
with open(path, "w", encoding="utf-8") as f:
    yaml.safe_dump(data, f, sort_keys=False, default_flow_style=False)
os.chmod(path, 0o600)
PY

cat > "$SYSCTL_FILE" <<'EOF'
net.ipv4.ip_forward=1
EOF
sysctl --system >/dev/null

if ! netplan generate; then
  red "Netplan inválido. Restaurando backup..."
  rm -rf "$NETPLAN_DIR"
  cp -a "$BACKUP_DIR/netplan" "$NETPLAN_DIR"
  [[ -f "$BACKUP_DIR/$(basename "$SYSCTL_FILE")" ]] && cp -a "$BACKUP_DIR/$(basename "$SYSCTL_FILE")" "$SYSCTL_FILE" || rm -f "$SYSCTL_FILE"
  netplan generate || true
  die "Configuração restaurada. Nenhuma alteração de rede foi aplicada."
fi

echo
yellow "A próxima etapa pode interromper temporariamente o SSH se houver erro na rede."
read -rp "Confirma aplicar o Netplan com teste/rollback automático? [s/N]: " APPLY
APPLY="${APPLY,,}"
[[ "$APPLY" == "s" || "$APPLY" == "sim" || "$APPLY" == "y" || "$APPLY" == "yes" ]] || die "Alterações gravadas em Netplan, mas não aplicadas. Backup: $BACKUP_DIR"

if netplan try --timeout 60; then
  green "Netplan aplicado e confirmado."
else
  red "Netplan não foi confirmado ou falhou. Verifique a conectividade e o backup em $BACKUP_DIR."
  exit 1
fi

ip route replace "$SECOND_CIDR" via "$NEXT_HOP" dev "$IFACE" metric 100
systemctl enable --now tailscaled >/dev/null
tailscale set --advertise-routes="${PRIMARY_CIDR},${SECOND_CIDR}"

echo
green "CONFIGURAÇÃO CONCLUÍDA."
echo "Primeira rede anunciada: $PRIMARY_CIDR"
echo "Segunda rede anunciada : $SECOND_CIDR"
echo "Rota para segunda rede : via $NEXT_HOP dev $IFACE"
echo
yellow "IMPORTANTE: no painel Admin do Tailscale, aprove as DUAS rotas anunciadas."
yellow "O roteador $NEXT_HOP precisa ter rota/encaminhamento para $SECOND_CIDR."
echo
echo "Verificações:"
echo "  sysctl net.ipv4.ip_forward"
echo "  ip route"
echo "  tailscale status"
echo
echo "Backup: $BACKUP_DIR"
