# Script de configuração de rede das lojas

Configura um Ubuntu Server como roteador de sub-redes pelo Tailscale, anunciando **duas redes /26** da loja.

## Como configurar uma loja

No Ubuntu Server, conectado por SSH:

```bash
curl -fsSL https://raw.githubusercontent.com/renato847/script-netconfig/main/configurar-loja.sh -o configurar-loja.sh
sudo bash configurar-loja.sh
```

Durante a execução, informe a interface USB, o IP fixo do Ubuntu na rede da loja e confirme o resumo apresentado.

O script calcula a segunda rede conforme o padrão definido no projeto. Confira se a topologia da loja corresponde ao resumo antes de confirmar.

## Desligar a placa USB da loja

Para baixar e executar o script:

```bash
curl -fsSL https://raw.githubusercontent.com/renato847/script-netconfig/main/desligar-rede.sh -o desligar-rede.sh
sudo bash desligar-rede.sh
```

O script apresenta um menu numerado e permite escolher a interface secundária. Ele protege a interface da rota padrão, a interface usada pela sessão SSH (quando identificável) e as interfaces Tailscale/virtuais.

O desligamento por `ip link set down` é temporário. Para reativar a placa, use:

```bash
sudo ip link set dev NOME_DA_INTERFACE up
```

Substitua `NOME_DA_INTERFACE` pelo nome exibido no menu.

## Depois de configurar a rede

1. Abra o painel de administração do Tailscale.
2. Localize o equipamento Ubuntu da loja.
3. Aprove as duas rotas anunciadas pelo equipamento.
4. Teste o acesso aos dispositivos das duas redes.

## Atenção

- O Tailscale precisa estar instalado, conectado e autenticado antes de executar o script de configuração.
- Faça o primeiro teste em uma loja piloto.
- O script de desligamento não altera o Netplan nem remove a configuração persistente da interface; uma interface gerenciada pelo NetworkManager ou outro serviço pode voltar a subir conforme sua configuração.

## Atualizar os scripts

Os comandos `curl` acima sempre baixam a versão mais recente da branch `main`. Para atualizar um arquivo já baixado, execute novamente o comando correspondente.
