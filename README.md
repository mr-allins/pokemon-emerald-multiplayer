# Pokémon Emerald Multiplayer

Patch de fã para o Pokémon Emerald: o jogo em português do Brasil, com jogadores se encontrando
pela internet no próprio mapa para trocar, duelar e formar dupla.

> **Projeto de fã, sem fins lucrativos e sem relação com Nintendo, Game Freak, Creatures ou
> The Pokémon Company.** Pokémon é marca registrada dos seus donos. Este repositório **não contém
> ROM** e não indica onde conseguir uma: use a sua própria cópia do jogo.

---

## O que precisa

- A ROM do **Pokémon - Emerald Version (USA, Europe)**, da sua própria cópia:
  - SHA-1 `f3ae088181bf583e55daf962a92bb46f4f1d07b7`
  - CRC32 `1F1C08FB`
- O patch `Pokemon_Emerald_Multiplayer_vX.bps`, na aba [Releases](../../releases).
- O emulador [mGBA](https://mgba.io) 0.10 ou mais novo.
- O script [`multiplayer/emerald_mp_broker.lua`](multiplayer/emerald_mp_broker.lua) (também vai junto no Release).

## Como aplicar o patch

- **No navegador:** abra o [Rom Patcher JS](https://www.marcrobledo.com/RomPatcher.js/), escolha a
  ROM e o `.bps` e clique em *Apply patch*. Tudo roda no seu computador; nada é enviado.
- **No Windows:** [Floating IPS](https://github.com/Alcaro/Flips/releases) >
  *Apply Patch* > escolha o `.bps` e depois a ROM.

Se o programa disser que a ROM não confere, ela não é a versão indicada acima.

## Como jogar

Cada um, no seu PC:

1. Abra o mGBA e carregue a ROM com o patch (Arquivo > Carregar ROM).
2. Vá em Ferramentas > Scripting...
3. Na janela que abrir: Arquivo > Carregar script... e escolha `emerald_mp_broker.lua`.
4. Deixe essa janela aberta (pode minimizar).
5. Na primeira vez, o script pergunta em que **mundo** você quer entrar. Na linha de baixo da
   janela de Scripting, escreva, com as aspas, e aperte Enter:

   ```lua
   entrar("nome-do-mundo", "senha")
   ```

   - Todos do grupo precisam digitar o **mesmo** nome e a **mesma** senha.
   - O nome aceita só letras sem acento, números, `-` e `_`. A senha aceita qualquer coisa, menos aspas.
   - O script guarda o mundo e a senha e não pergunta mais. Para trocar, digite `entrar(...)` de novo.
6. Comece um jogo novo ou continue um save. Saves do Emerald original também abrem.

No jogo, os outros jogadores aparecem andando no mapa com o nome em cima. De frente para outro
jogador, aperte **A**: DUELAR / TROCAR / FORMAR DUPLA. O outro responde SIM ou NÃO; quem chamou
pode cancelar com B.

### Problemas

- *"Nenhum broker respondeu"*: confira a internet.
- *"Chegou mensagem com outra senha"*: alguém do grupo digitou a senha diferente.
- *"relógio ... errado"*: acerte a hora do computador.
- Travou numa troca ou num duelo: o script grava tudo em `emerald_mp_log.txt`, ao lado do script.
  Abra uma [issue](../../issues) com esse arquivo dos dois jogadores.
- Todos do grupo precisam usar o mesmo patch e o mesmo script.

---

## O que muda em relação ao Emerald original

Fora o que está abaixo, o jogo é o Emerald original.

### 1. Idioma
- Jogo em português do Brasil.
- Continuam em inglês: os nomes da Battle Frontier, as palavras do Easy Chat, os créditos, o Union
  Room e o Berry Fix.

### 2. Dificuldade
Escolhida no fim da fala do Prof. Birch, no começo do jogo. Não muda depois. Saves do Emerald
original abrem no modo Casual.

**Casual:** o Emerald original.

**Tático:**
- Estilo de batalha sempre em MANTER (sem troca grátis depois de derrubar o adversário).
- Level Cap: os Pokémon não passam do nível-limite até a próxima insígnia.
  Limites: 15, 19, 24, 29, 31, 33, 42 e 46; na Liga, 58. Sem limite depois da Liga.
- No máximo 2 itens da mochila por batalha contra treinador (Pokébolas não contam).
- Selvagens: o nível acompanha o seu time, mas nunca fica abaixo do original; IVs e golpes
  melhores; os totalmente evoluídos podem segurar item.
- Treinadores: o nível acompanha a média do seu time, mas nunca fica abaixo do original; golpes,
  natureza e EVs melhores; IA mais esperta conforme o nível do treinador.
- A Battle Frontier é igual ao original.

### 3. Pokémon seguidor
- O primeiro Pokémon vivo do time anda atrás de você, inclusive em cenas e beirais.

### 4. Pokémon selvagens visíveis
- Em terra, os selvagens aparecem andando no mapa e a batalha começa ao encostar neles. Não há
  encontro aleatório a cada passo.
  - Mais longe, aparecem como grama mexendo (ou poeira em cavernas e areia).
  - Espécies, níveis e Repel funcionam como no original.
- Na água aparecem sombras. Surfando, o encontro é aleatório, como no original.
- No Mt. Pyre aparecem fantasmas, e o encontro é aleatório, como no original.
- Latios/Latias errante também aparece andando no mapa, na rota onde estiver.
- Pesca, Rock Smash, Sweet Scent, Safari Zone, Battle Pike e Battle Pyramid são como no original.

### 5. Batalha
- **R** lança a última Pokébola usada (batalha selvagem simples). Segurar R e apertar
  esquerda/direita troca a Pokébola.
- **L** no menu de golpes mostra poder, precisão e descrição do golpe.

### 6. Dia e noite
- Manhã das 4h às 10h, dia das 10h às 20h, noite das 20h às 4h.
- Ao ar livre a tela escurece à noite.
- Online, a hora vem do relógio do computador e é a mesma para todos do mundo.
- Espeon evolui de manhã ou de dia e Umbreon à noite.
- OPÇÕES, página 2 (L/R no menu de opções):
  - HORÁRIO e DIA: real ou fixado por você.
  - ESPEON/UMBREON: PERÍODOS (acima) ou ORIGINAL (regra do Emerald).
- O aviso de bateria acabada na tela inicial foi retirado.

### 7. Multiplayer
- Até 254 jogadores por mundo.
- No mapa aparecem até 30 outros jogadores ao mesmo tempo (os mais próximos), do seu mapa e dos
  mapas vizinhos.
  - Cada um aparece com o nome em cima e com o seguidor (o seguidor só para os mais próximos).
  - Ninguém esbarra em outro jogador.
  - Ao entrar num mapa, quem está parado lá pode levar até 2 segundos para aparecer.
- **Trocar:**
  - Troca como a do cabo do Emerald, pela internet.
  - O jogo pede para salvar antes.
  - Se a conexão cair durante a gravação, veja *Troca que caiu*, logo abaixo.
- **Duelar:**
  - O time luta curado e volta como estava. Desmaio em duelo não conta.
  - Sem Level Cap nem limite de itens, mesmo no Tático.
  - Jogadores de dificuldades diferentes podem trocar e duelar entre si.
- **Formar dupla:**
  - Dupla contra dupla faz um duelo 2 contra 2 (até 3 Pokémon cada).
  - O parceiro aparece no mapa da região, com rosto de contorno azul.
  - Quando ele está fora da tela, o rosto aparece na borda, do lado onde ele está.
- Se o outro jogador sumir no meio de uma troca ou duelo, depois de 15 segundos o jogo encerra com
  uma mensagem, sem travar.
- **Troca que caiu:** se a conexão cair (ou o jogo for fechado) enquanto a troca está sendo
  gravada, a troca pode ficar feita para um e não para o outro.
  - Quando os dois entram no mesmo mundo de novo, o jogo resolve sozinho em poucos segundos e
    mostra se a troca foi concluída ou desfeita.
  - Se isso não acontecer (um está offline, ou o outro não aparece), o jogo avisa e pergunta o que
    fazer:
    - "Ficar com <recebido>?" SIM = a troca vale.
    - "Ficar com o seu <seu>?" SIM = a troca não vale.
    - NÃO nas duas = decidir depois (o aviso volta quando o jogo abrir).
  - Antes de responder, converse com o outro jogador e escolham **a mesma coisa**. Se cada um
    escolher uma coisa diferente, um Pokémon fica duplicado e o outro some.
  - Enquanto a troca não for resolvida, não dá para fazer outra troca.
- O avanço rápido do emulador pode ser usado, inclusive em trocas e duelos.

### 8. Cartão de Treinador
- Igual ao original, com MONEY e TIME traduzidos para DINHEIRO e TEMPO.

---

## Como funciona a conexão

Não há servidor do projeto. O script do mGBA lê e escreve uma área de memória do jogo (a "caixa
de correio") e troca as mensagens por **brokers MQTT públicos e gratuitos**, dois ao mesmo tempo
(se um cai, o outro cobre). O nome do mundo vira um código e cada mensagem é assinada com a senha;
o que não confere é descartado. Para usar um servidor do seu grupo, veja [COMO_EDITAR.md](COMO_EDITAR.md).

## Créditos

Veja [CREDITOS.md](CREDITOS.md).

## Licença

O script e a documentação deste repositório estão sob a [licença MIT](LICENSE). Ela não cobre
Pokémon nem o conteúdo de terceiros listado em [CREDITOS.md](CREDITOS.md).
