# Script de configuração de rede das lojas

Configura um Ubuntu Server como roteador de sub-redes pelo Tailscale, anunciando **duas redes /26** da loja.

## Como usar

No Ubuntu Server, conectado por SSH:

```bash
curl -fsSL https://raw.githubusercontent.com/renato847/script-netconfig/main/configurar-loja.sh -o configurar-loja.sh
sudo bash configurar-loja.sh
```

## Durante a execução

Informe:

1. **Interface USB** ligada à rede da loja (ex.: `enx00e04c680508`).
2. **IP fixo do Ubuntu** nessa rede (ex.: `10.102.205.84`). O script usa máscara `/26`.
3. A segunda rede e o próximo salto são calculados automaticamente: rede terminada em `.192/26` e roteador terminado em `.126`.

Confira o resumo e confirme com `s`, `sim`, `SIM` ou `yes` (não diferencia maiúsculas de minúsculas). A segunda confirmação do Netplan aceita as mesmas respostas.

> Padrão adotado: o script calcula a segunda rede terminada em `.192/26` e o próximo salto terminado em `.126` a partir do IP informado. Use este padrão somente nas lojas em que essa topologia esteja correta.

## Depois de configurar

1. Abra o painel de administração do Tailscale.
2. Localize o equipamento Ubuntu da loja.
3. Aprove as **duas rotas** anunciadas pelo equipamento.
4. Teste o acesso aos dispositivos das duas redes.

## Atenção

- O Tailscale precisa estar instalado, conectado e autenticado antes de executar.
- A interface principal de internet/SSH não deve ser selecionada como interface USB da loja.
- O roteador indicado como próximo salto precisa encaminhar o tráfego para a segunda rede.
- O script faz backup de `/etc/netplan` em `/root/netconfig-backup-...`.
- Faça o primeiro teste em uma loja piloto antes de replicar nas demais.

## Atualizar o script

Para baixar a versão mais recente, repita o comando `curl` da seção **Como usar**.
