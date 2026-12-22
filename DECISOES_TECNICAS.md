# Decisões técnicas do multiplayer

Este documento registra as decisões de projeto do multiplayer e as justificativas de cada uma. O
foco é computação: como levar um protocolo feito para um cabo físico, síncrono e ponto a ponto,
para uma rede pública, assíncrona e sem garantias, com centenas de participantes e sem servidor
próprio, sem reescrever a aplicação. O Pokémon Emerald é o ambiente em que isso foi aplicado.

Cada seção traz o problema, como ele é visto na literatura, as estratégias usadas e o resultado.

---

## 0. A situação inicial e a escolha do MQTT

**Situação inicial.** O multiplayer original do Emerald é o cabo de link do GBA: os aparelhos trocam
dados a cada quadro e andam juntos, com 2 jogadores (troca e duelo) ou 4 (batalha em dupla), na
mesma sala. O objetivo era levar isso para a internet com três requisitos: nenhum servidor próprio
(qualquer pessoa joga anos depois só com o emulador, sem ninguém hospedar ou manter nada), muitos
jogadores ao mesmo tempo e nenhuma reescrita da lógica de troca e batalha.

**Decisão.** A comunicação passa por brokers MQTT públicos e gratuitos.

- **O que é o MQTT:** um protocolo de publicação e assinatura. Ninguém manda mensagem para alguém:
  publica num tópico, e o broker entrega a quem assinou esse tópico.
- **Origem:** foi criado em 1999 por Andy Stanford-Clark (IBM) e Arlen Nipper para monitorar
  oleodutos por satélite, onde a banda era escassa e a conexão não era confiável. A versão 3.1.1, a
  que o script usa, virou padrão OASIS em 2014.
- **Por que serve aqui:** já existem brokers públicos e gratuitos funcionando, então a
  infraestrutura deixa de ser do projeto. E o modelo de publicação e assinatura permite que cada
  jogador receba só o que interessa a ele (seção 3).

**Com o que o projeto se parece.** A comparação mais próxima é com a Internet das Coisas, o uso
dominante do MQTT (sensores, automação residencial, telemetria industrial):

| | Internet das Coisas | Este projeto |
|---|---|---|
| Quem publica | Milhares de dispositivos pequenos | Centenas de emuladores |
| O que manda | Estado curto (temperatura, posição) | Estado curto (20 bytes de posição e aparência) |
| Frequência | Alta | Alta |
| Rede | Instável | Instável |
| Intermediário | Um broker | Um broker |

Jogos online comerciais quase sempre usam protocolos próprios sobre UDP, com servidor autoritativo.
Usar MQTT num jogo é incomum, e isso é parte do que torna o projeto interessante: o jogo foi tratado
como uma rede de sensores que, de vez em quando, precisa de uma conversa ponto a ponto (troca e
duelo).

---

## 1. O meio público e sem garantias

**Problema.** Brokers públicos gratuitos:
- perdem mensagens;
- caem sem aviso;
- limitam envios (o EMQX aceita 10 por segundo e descarta o excesso calado);
- são abertos: qualquer um pode ler e publicar em qualquer tópico.

**Como a academia vê.** É o modelo de canal não confiável (*best-effort*), o mesmo do IP. A
literatura separa três propriedades que o canal não dá e que precisam ser construídas em cima dele:
disponibilidade, entrega e autenticidade.

**Onde construir as garantias.** O MQTT tem níveis de entrega garantida (QoS 1 e 2), mas eles valem
entre cada participante e o broker, não de um jogador até o outro. Pelo argumento fim a fim (Saltzer,
Reed e Clark, 1984), uma garantia só é completa quando é construída nas pontas. Por isso o script usa
o nível mais simples (QoS 0) e faz a confirmação e o reenvio entre os próprios jogadores.

**Estratégias e embasamento:**
- **Disponibilidade, com replicação ativa.** Tudo vai por dois brokers ao mesmo tempo. Se um cai, o
  outro já está entregando, sem tempo de troca. O custo da redundância é a duplicata: a mesma
  mensagem chega duas vezes. A solução é o receptor idempotente, que descarta o que já viu pelo
  número da mensagem. Na literatura, entrega "pelo menos uma vez" mais idempotência dá o efeito de
  "exatamente uma vez".
- **Entrega, com ARQ (*Automatic Repeat reQuest*).** É a família de técnicas do TCP: cada mensagem
  tem um número, o receptor confirma e o emissor reenvia o que não foi confirmado. A confirmação
  também é uma publicação: quem recebeu publica qual é o próximo número que espera. Só as mensagens
  de convite, troca e duelo passam por isso; a posição é enviada o tempo todo, e a próxima corrige a
  que se perdeu.
- **Limite de envios, com agregação.** Em vez de publicar cada mensagem, o script junta tudo a cada
  8 quadros, cerca de 7,5 publicações por segundo, abaixo do limite. É a mesma ideia do algoritmo de
  Nagle (1984), que junta pacotes pequenos no TCP para não desperdiçar a rede.
- **Autenticidade, com código de autenticação de mensagem (MAC).** Cada mensagem é assinada com a
  senha do mundo, e o que não confere é descartado. O nome do mundo vira um código, para não
  aparecer em claro nos tópicos. Para impedir que uma mensagem antiga seja reenviada por terceiros
  (ataque de repetição), as mensagens levam o horário. Por isso existe o aviso de "relógio errado":
  a tolerância é de 10 minutos entre os computadores. Não há cifra: a decisão foi proteger contra
  falsificação, não contra leitura. Isso basta para o modelo de ameaça de um grupo de amigos.

**Resultado.** A rede de teste com 10% de perda proposital entregou tudo. Troca e duelo passaram
pelos brokers públicos com o script real dentro do mGBA.

---

## 2. Como um jogo de cabo comporta 254 jogadores

**Problema.** O Emerald foi feito para cabo, com 2 jogadores (troca, duelo) ou 4 (batalha em
dupla). O hack do Quetzal parava em 4 por isso. Como chegar a centenas sem reescrever o jogo?

**A chave: o jogo nunca vê os 254.** Ele vê duas coisas que já sabia tratar:
1. **Até 30 personagens no mapa.** O motor do Emerald já desenha dezenas de personagens por mapa
   (moradores, treinadores). Um jogador remoto é, para o jogo, um personagem que anda conforme a
   posição que chega pela caixa de correio. A edição foi aumentar a quantidade de personagens
   permitida e ensinar o jogo a ler a posição da caixa.
2. **Uma ligação de 2 ou 4 jogadores.** Troca e duelo continuam sendo o que sempre foram. Na hora
   do convite, a ligação abre só entre os envolvidos.

A escala inteira mora fora do jogo, no script e na rede:
- o script conhece todos da sala por um código de rede (cid);
- traduz cada cid para um id compacto de 0 a 253 (um byte, que é o que cabe na caixa);
- escolhe os 30 mais próximos para ocupar os lugares visíveis (filtragem por relevância: numa região
  lotada chegam todos, mas o custo na tela tem um teto).

**Embasamento:**
- **Arquitetura em camadas.** É a mesma lógica do modelo OSI: a aplicação (o jogo) não sabe que o
  transporte mudou.
- **Indireção.** O id de 0 a 253 é uma camada de tradução entre a identidade de rede e o que o jogo
  entende. Na computação se diz que todo problema se resolve com mais um nível de indireção (frase
  atribuída a David Wheeler).
- **O cliente como visão.** Como num MMO, cada cliente só desenha uma parte do mundo, não o mundo
  inteiro.
- **Autoridade no cliente.** No mapa, cada jogo decide sobre o próprio jogador e só informa o
  resultado. Ninguém espera por ninguém, então mais gente no mundo não atrasa quem já está nele. O
  preço é confiar no que o outro informa, o que basta para um grupo de amigos.

**O erro que travou isso por um tempo.** O limite de 16 era um acoplamento meu entre o tamanho da
sala e o número de lugares na tela, não uma limitação do jogo. Desacoplar a sala (quem existe) da
tela (quem eu vejo) liberou a escala.

**Resultado:**
- 254 por sala, 30 na tela.
- Testado com 34 e 42 jogadores simulados: os 30 mais próximos aparecem.
- O limite real passou a ser medido no hardware emulado: a memória de vídeo dos sprites.

---

## 3. A estrutura de assinaturas

**Problema.** Se todos ouvem todos, cada jogador recebe as mensagens de todos os outros. O tráfego
total cresce com o quadrado do número de jogadores, e cada emulador gastaria tempo processando
gente que está do outro lado de Hoenn.

**Como a academia vê.** É o problema de *interest management* (gerenciamento de interesse),
clássico em simulação distribuída e MMOs. A ideia é que cada participante só receba o que pode
afetá-lo, a sua área de interesse. As soluções conhecidas dividem o mundo em células ou zonas, e
cada cliente assina as células ao redor.

**Estratégia.** O Emerald já vem dividido em células: os mapas, com uma lista de quais estão
ligados a quais (as conexões de borda, usadas para a câmera passar de uma rota para a cidade).
Usamos essa divisão pronta. O modelo é publicação e assinatura por tópico: cada mapa é um tópico.
- Cada jogador publica o próprio estado no tópico do mapa onde está.
- Cada jogo assina o tópico do mapa atual e dos mapas ligados a ele.
- Ao trocar de mapa, o script ajusta as assinaturas: entra nos novos vizinhos e sai dos que
  deixaram de ser vizinhos.
- Fora da geografia, cada jogo também ouve a dupla e quem está conversando com ele (convite, troca,
  duelo), onde quer que estejam. Por isso a dupla aparece no mapa da região mesmo longe.

**Resultado.** O custo de cada jogador depende da densidade ao redor dele, não do tamanho do mundo.
Um mundo com 254 pessoas espalhadas pesa para cada um o mesmo que um mundo pequeno.

---

## 4. O tempo: velocidades diferentes

**Como surgiu.** No 3º teste entre PCs (12/11), com avanço rápido ligado, apareceu "Communication
error" e uma troca em que um salvou e o outro não. Sem avanço rápido, tudo passou. Em 05/12, a
ferramenta de teste reproduziu o defeito com um jogo a 16x e o outro normal, e foram achadas quatro
causas.

**A raiz comum.** O código do cabo mede o tempo em quadros do próprio jogo e supõe que o outro anda
no mesmo ritmo. No cabo isso é verdade, porque o próprio cabo sincroniza os dois aparelhos. Na
internet, cada emulador anda na sua velocidade.

**Como a academia vê.** Em sistemas assíncronos não existe relógio comum, e o tempo local de um
participante não diz nada sobre o do outro (Lamport, 1978, sobre tempo lógico). O resultado FLP
(Fischer, Lynch e Paterson, 1985) prova que, num sistema assíncrono em que um participante pode
falhar, nenhum algoritmo determinístico garante o consenso. A dificuldade por trás é que não dá para
distinguir com certeza um participante lento de um que morreu. Por isso a literatura de detectores de falha
(Chandra e Toueg, 1996) trata qualquer prazo como uma suspeita, que precisa se adaptar ao
comportamento observado.

**As quatro causas, cada uma com a sua solução e o seu embasamento:**
1. **Prazo vencendo cedo.** O jogo esperava 300 quadros (5 s) pelo outro ao abrir a troca. A 16x,
   esses 300 quadros passam em 0,3 s reais, e o jogo rápido desistia antes de o lento chegar.
   - **Solução:** o script mede a velocidade real do emulador e passa para o jogo, que multiplica o
     prazo por ela.
   - **Embasamento:** prazo adaptativo, de detectores de falha.
2. **Fila descartando os mais antigos.** O jogo rápido mandava pacotes antes de o lento abrir a
   ligação. A fila de 32 enchia e jogava fora os mais velhos.
   - **Solução:** o pacote fica guardado do lado de quem recebe (na caixa de correio e, se ela
     encher, no script), e o jogo só pega o próximo quando tem lugar. Quem envia não é freado: o
     excesso espera no receptor, em vez de se perder.
   - **Embasamento:** *buffering*, no modelo produtor-consumidor.
3. **Bloco novo sobrescrevendo um não lido.**
   - **Solução:** segurar o bloco novo até o anterior ser lido.
   - **Embasamento:** o mesmo modelo, agora com buffer limitado a um bloco (Dijkstra).
4. **Pergunta e resposta fora de ordem na troca.** O mestre pedia a próxima parte do time, e o lado
   lento respondia antes de prepará-la. Além disso, um reinício de estado apagava o bloco adiantado.
   - **Solução:** pela rede, cada lado manda a própria parte quando ela fica pronta, em vez de
     esperar o pedido.
   - **Embasamento:** trocar uma chamada síncrona (pergunta e resposta) por troca de mensagens
     assíncrona, eliminando a dependência de ordem.

**Resultado.** Troca e duelo passaram com um jogo a 16x e o outro normal, nos dois sentidos, e com
os dois a 16x.

---

## 5. A numeração divergente

**Como surgiu.** No mesmo teste de 12/11, depois de um tempo os convites pararam de chegar, nos dois
sentidos. O log mostrou a sequência:
1. Um dos jogos ficou parado ou em avanço rápido e publicou com ritmo irregular.
2. O script do outro lado passou um tempo sem notícias e deu esse jogador como "saiu".
3. Ao dar alguém como "saiu", o script zerava a numeração das mensagens daquele jogador, mas só do
   lado dele.
4. O jogador "que saiu" não tinha saído e continuou com a numeração antiga.
5. Daí em diante, o receptor via números fora do esperado e descartava tudo como repetido ou
   inválido.

**Como a academia vê.** São dois problemas conhecidos:
- **Detector de falha não confiável:** "sumiu por um tempo" é uma suspeita, não um fato (de novo FLP
  e Chandra–Toueg). O erro foi tratar a suspeita como certeza e agir de forma irreversível (zerar o
  estado).
- **Estado divergente entre as pontas:** os dois lados passaram a ter visões diferentes da mesma
  sessão, e nenhum mecanismo os trazia de volta. O TCP resolve isso com o *handshake* inicial, em
  que as duas pontas combinam os números de partida. Sistemas distribuídos usam épocas ou números
  de encarnação para reconhecer uma sessão nova.

**Solução e por que assim:**
- **Não zerar a numeração quando alguém some.** Se a suspeita estiver errada, nada se perde.
- **Ressincronizar quando as pontas desencontram.** Se a diferença passar de 512, o receptor adota a
  numeração do emissor. É uma janela de ressincronização: as pontas se reencontram sozinhas, sem
  precisar de um *handshake* novo.
- **Manter a numeração também quando a própria conexão cai.** Se os dois brokers caem para um
  jogador, ele conserva os números que tinha. As mensagens que estavam sem confirmação são
  descartadas, porque são de uma conversa que caiu, e a numeração salta mais de 512. O outro lado
  reconhece o salto e recomeça por ela na hora.
- **Garantir que o sistema continue andando (*liveness*):** uma mensagem que falta há 10 s é pulada,
  e uma sem confirmação há 30 s é abandonada. Assim, uma perda nunca trava a fila para sempre. A
  escolha foi seguir em frente em vez de esperar a completude perfeita, que num meio público pode
  não vir.
- **Prazos escalados pela velocidade medida** (publicação, reenvio, "saiu"), a mesma correção da
  seção 4.

**Resultado.** Passou no teste com 10% de perda e com um cenário criado para esse defeito: o jogador
B parado 20 s enquanto A está em avanço rápido. A troca pelo broker no mGBA também passou. A queda
dos dois brokers foi testada com brokers simulados: os convites voltam a chegar nos dois sentidos, sem
repetição.

---

## 6. A atomicidade

A última suposição quebrada foi a de que a troca termina para os dois ou para nenhum. Pelo cabo, a
queda simultânea era rara. Pela internet, um grava e o outro não. Isso é o problema dos Dois
Generais, que não tem solução completa entre dois participantes.

**Estratégias e embasamento:**
- **Commit em duas fases (2PC).** Primeiro os dois lados se preparam e gravam um registro da troca.
  Depois um deles, o coordenador, confirma. A gravação é feita em quatro passos, cada um só depois do
  anterior.
- **Imagem anterior e imagem posterior.** O registro guarda o Pokémon que saiu e o que chegou, nos
  dois lados. É o que os bancos de dados fazem para conseguir tanto desfazer quanto refazer uma
  operação.
- **Reconciliação.** Se a conexão cai entre as fases, a troca fica como uma transação em dúvida.
  Quando os dois se reencontram na rede, os registros são comparados e a troca é concluída ou
  desfeita sozinha.
- **Decisão heurística.** Sem reencontro, a rede não tem como resolver. Nos bancos de dados, um
  operador resolve a transação presa à mão; aqui, os operadores são os próprios jogadores. O jogo
  avisa e pergunta se a troca vale, e eles combinam a resposta.

**Resultado.** Não se eliminou a incerteza, escolheu-se onde ela fica: com quem pode resolvê-la (os
jogadores), em vez de virar duplicação silenciosa. O risco que sobra é cada um escolher uma coisa. Ele
foi aceito, porque o objetivo é não punir quem joga de forma casual por uma queda de conexão.
