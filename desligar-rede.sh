#!/usr/bin/env bash
# Desliga temporariamente uma interface de rede secundaria.
# Protege a interface da rota padrao, a interface Tailscale e a interface
# usada pela sessao SSH quando SSH_CONNECTION estiver disponivel.

set -Eeuo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Execute com sudo:"
    echo "  sudo bash desligar-rede.sh"
    exit 1
fi

command -v ip >/dev/null 2>&1 || {
    echo "Erro: comando 'ip' nao encontrado (instale iproute2)."
    exit 1
}

DEFAULT_IF="$(ip -4 route show default 2>/dev/null | awk 'NR==1 {for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"

SSH_IF=""
if [[ -n "${SSH_CONNECTION:-}" ]]; then
    SSH_CLIENT_IP="$(awk '{print $1}' <<< "$SSH_CONNECTION")"
    SSH_IF="$(ip route get "$SSH_CLIENT_IP" 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}' || true)"
fi

declare -a CANDIDATAS=()

for path in /sys/class/net/*; do
    iface="${path##*/}"

    # Ignora loopback e interfaces virtuais.
    case "$iface" in
        lo|tailscale*|docker*|br-*|veth*|virbr*|tun*|tap*|wg*)
            continue
            ;;
    esac

    # Nunca oferece a interface da rota padrao ou a interface da sessao SSH.
    [[ -n "$DEFAULT_IF" && "$iface" == "$DEFAULT_IF" ]] && continue
    [[ -n "$SSH_IF" && "$iface" == "$SSH_IF" ]] && continue

    CANDIDATAS+=("$iface")
done

echo "=========================================="
echo "       DESLIGAR PLACA DE REDE"
echo "=========================================="
echo "Interface da rota padrao protegida: ${DEFAULT_IF:-nao identificada}"
echo "Interface da sessao SSH protegida: ${SSH_IF:-nao identificada}"
echo "Interface Tailscale (tailscale0): sempre protegida"
echo

if (("${#CANDIDATAS[@]}" == 0)); then
    echo "Nenhuma interface secundaria disponivel."
    exit 0
fi

echo "Interfaces disponiveis:"
for i in "${!CANDIDATAS[@]}"; do
    iface="${CANDIDATAS[$i]}"
    state="$(cat "/sys/class/net/$iface/operstate" 2>/dev/null || echo desconhecido)"
    printf "  %d) %-22s estado: %s\n" "$((i+1))" "$iface" "$state"
done

echo
read -r -p "Digite o numero da placa que deseja desligar: " escolha

if [[ ! "$escolha" =~ ^[0-9]+$ ]] || (( escolha < 1 || escolha > ${#CANDIDATAS[@]} )); then
    echo "Opcao invalida. Nenhuma alteracao foi feita."
    exit 1
fi

SELECIONADA="${CANDIDATAS[$((escolha-1))]}"

echo
echo "Selecionada: $SELECIONADA"
read -r -p "Confirma desligar esta interface? (s/N): " confirma

case "$confirma" in
    s|S|sim|SIM|Sim|y|Y|yes|YES)
        ip link set dev "$SELECIONADA" down
        echo "Interface $SELECIONADA desligada."
        echo "O desligamento e temporario; pode ser revertido ao ligar a interface ou reiniciar."
        ;;
    *)
        echo "Operacao cancelada."
        ;;
esac
