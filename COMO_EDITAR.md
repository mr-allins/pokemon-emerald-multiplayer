# Como editar o script

Tudo fica no começo de [`multiplayer/emerald_mp_broker.lua`](multiplayer/emerald_mp_broker.lua).
Todos do grupo precisam do mesmo arquivo: quem editar manda o `.lua` novo para os outros.

## Mundo e senha fixos

Na primeira vez o script pergunta o mundo e a senha (`entrar("mundo", "senha")` na janela de
Scripting) e guarda em `emerald_mp_mundo.txt`, ao lado do script.

Quem distribui o script para um grupo pode deixar os dois escritos no começo do arquivo; aí ele
não pergunta e ignora o arquivo:

```lua
local MUNDO = "meu-grupo"
local SENHA = "segredo-do-grupo"
```

Só se enxerga quem tem os dois iguais. O nome do mundo não aparece na rede (vira um código), e
cada mensagem é assinada com a senha: o que não confere é descartado. O conteúdo (nome e posição
do jogador) não é escondido, só protegido contra falsificação.

## Onde os jogos se encontram

Lista `BROKERS`. O script fala o protocolo MQTT 3.1.1, e qualquer servidor MQTT serve:

- **Brokers públicos gratuitos** (padrão): ninguém hospeda nada. Podem cair ou limitar.
- **Servidor do grupo** (uma VPS ou o PC de alguém): instale o [Mosquitto](https://mosquitto.org),
  deixe a porta 1883 aberta e ponha o endereço na lista, sozinho ou em primeiro:

```lua
local BROKERS = {
	{ "meu-servidor.exemplo.com", 1883 },
}
```

Se o servidor pedir login: `{ "endereco", 1883, "usuario", "senha" }`. A conexão é TCP sem
criptografia. No PC de alguém, os outros precisam alcançar a porta (redirecionar a porta 1883 no
roteador, ou todos na mesma VPN).

`CONEXOES` (padrão 2) é quantos servidores da lista o script usa ao mesmo tempo; tudo vai pelos
dois e o repetido é descartado. Com um servidor só na lista, ele usa um.

## Quem cada jogo ouve

Cada jogador publica no canal do mapa onde está. Cada jogo ouve só o mapa atual e os mapas
ligados a ele, mais a dupla e quem está conversando com ele (convite, troca, duelo), onde quer que
estejam. Por isso um mundo com muita gente espalhada não pesa. Para limitar ainda mais (por
exemplo, não ouvir os mapas vizinhos), mexa na função `assinaturasDesejadas`.
