#!/usr/bin/env bash
# Alterna uma interface de rede secundaria entre ligada e desligada.
# Protege a interface da rota padrao, Tailscale e a interface da sessao SSH.

set -Eeuo pipefail

if [[ "$EUID" -ne 0 ]]; then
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

    case "$iface" in
        lo|tailscale*|docker*|br-*|veth*|virbr*|tun*|tap*|wg*)
            continue
            ;;
    esac

    [[ -n "$DEFAULT_IF" && "$iface" == "$DEFAULT_IF" ]] && continue
    [[ -n "$SSH_IF" && "$iface" == "$SSH_IF" ]] && continue

    CANDIDATAS+=("$iface")
done

echo "=========================================="
echo "   LIGAR / DESLIGAR PLACA DE REDE"
echo "=========================================="
echo "Interface da rota padrao protegida: ${DEFAULT_IF:-nao identificada}"
echo "Interface da sessao SSH protegida: ${SSH_IF:-nao identificada}"
echo "Tailscale: sempre protegida"
echo

if (("${#CANDIDATAS[@]}" == 0)); then
    echo "Nenhuma interface secundaria disponivel."
    exit 0
fi

echo "Interfaces disponiveis:"
for i in "${!CANDIDATAS[@]}"; do
    iface="${CANDIDATAS[$i]}"
    flags="$(cat "/sys/class/net/$iface/flags" 2>/dev/null || echo 0)"
    if (( flags & 1 )); then
        acao="DESLIGAR"
    else
        acao="LIGAR"
    fi
    carrier="$(cat "/sys/class/net/$iface/carrier" 2>/dev/null || echo "?")"
    if [[ "$carrier" == "1" ]]; then
        link="com sinal"
    elif [[ "$carrier" == "0" ]]; then
        link="sem sinal"
    else
        link="sinal desconhecido"
    fi
    printf "  %d) %-22s %-9s (%s)\n" "$((i+1))" "$iface" "$acao" "$link"
done

echo
read -r -p "Digite o numero da placa: " escolha

if [[ ! "$escolha" =~ ^[0-9]+$ ]] || (( escolha < 1 || escolha > ${#CANDIDATAS[@]} )); then
    echo "Opcao invalida. Nenhuma alteracao foi feita."
    exit 1
fi

SELECIONADA="${CANDIDATAS[$((escolha-1))]}"
flags="$(cat "/sys/class/net/$SELECIONADA/flags" 2>/dev/null || echo 0)"

if (( flags & 1 )); then
    ACAO="desligar"
    COMANDO="down"
else
    ACAO="ligar"
    COMANDO="up"
fi

echo
echo "Placa selecionada: $SELECIONADA"
read -r -p "Confirma $ACAO a placa $SELECIONADA? (s/N): " confirma

case "$confirma" in
    s|S|sim|SIM|Sim|y|Y|yes|YES)
        ip link set dev "$SELECIONADA" "$COMANDO"
        echo "Comando executado: $SELECIONADA $COMANDO."
        ;;
    *)
        echo "Operacao cancelada."
        ;;
esac
