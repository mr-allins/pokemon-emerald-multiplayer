-- Emerald Multiplayer SEM servidor proprio: os jogos se encontram por um broker MQTT publico.
-- Ninguem precisa hospedar nada. Quem estiver no mesmo MUNDO aparece para os outros.
--
-- Como usar: abra a ROM no mGBA (0.10 ou mais novo), depois Ferramentas > Scripting...,
-- e nessa janela Arquivo > Carregar script... escolhendo este arquivo.
--
-- Mundo e senha: na primeira vez o script PERGUNTA. Na janela de Scripting, na linha de baixo
-- (onde se digita), escreva e aperte Enter:
--        entrar("nome-do-mundo", "senha")
-- So se enxerga quem digitou o MESMO mundo e a MESMA senha, igualzinhos. O script guarda os dois
-- no arquivo emerald_mp_mundo.txt (ao lado deste) e nao pergunta mais; para trocar, digite
-- entrar(...) de novo. Sem senha -- entrar("nome") -- funciona, mas quem souber o nome entra.
--
-- Quem preferir pode deixar escrito aqui (ai o script nao pergunta e ignora o arquivo):
local MUNDO = ""
local SENHA = ""

-- Onde os jogos se encontram, tentados em ordem. Ja vem com brokers MQTT publicos e gratuitos
-- (ninguem precisa hospedar nada). Para usar um servidor do grupo (uma VPS ou o PC de alguem com
-- um broker MQTT 3.1.1, por exemplo o Mosquitto), ponha o endereco dele aqui, sozinho ou em
-- primeiro:  { "endereco", porta }  ou, se ele pedir login,  { "endereco", porta, "usuario", "senha" }
-- (porta TCP sem criptografia). Ver COMO_EDITAR.md.
local BROKERS = {
	{ "broker.emqx.io", 1883 },
	{ "test.mosquitto.org", 1883 },
	{ "broker.hivemq.com", 1883 },
	{ "mqtt.eclipseprojects.io", 1883 },
}

------------------------------------------------------------------------------------------
-- O jogo guarda na memoria uma "caixa de correio" (struct MpMailbox, include/multiplayer.h).
-- Cada jogador da rede tem um codigo proprio (cid). O jogo conhece os outros por um id de 0 a 253:
-- este script da um id a cada cid (0 e este jogador) e escolhe quais ocupam os lugares da caixa
-- (os que aparecem na tela).

local MAGIC = "EMMPBOX1"
local VERSAO = 3
local EWRAM, EWRAM_TAM = 0x02000000, 0x40000
local O_VERSAO, O_LIGADO, O_MEU_NUM, O_SAI_FIM, O_SAI_INI, O_ENT_FIM, O_ENT_INI, O_PULSO = 8, 9, 10, 11, 12, 13, 14, 15
local O_LOCAL, O_SAIDA, O_ENTRADA, O_DEBUG, O_VEL = 0x14, 0x28, 0x2A8, 0x528, 0x538
local O_DUPLA, O_NVIZINHOS, O_VIZINHOS, O_REGIAO, O_REGIAO_DUPLA = 0x53E, 0x53F, 0x540, 0x550, 0x552
local O_NLUGARES, O_DESLOC, O_PRESENTES, O_LUGARES = 0x554, 0x558, 0x578, 0x598
local TAM_ESTADO, TAM_MSG, FILA, MAX_IDS = 20, 20, 32, 254
local MSG_ANSWER, MSG_GO = 3, 6
local MEU_NUM = 0                 -- o id deste jogador; os outros recebem 1 a 253
local SUMIU = 60 * 10             -- quadros sem noticia de um jogador = saiu
local FIXO = 60 * 60 * 30         -- quem conversou com este jogador fica com lugar por 30 minutos
local PREFIXO = "emmp/v4/"
local TOLERANCIA = 600           -- segundos de diferenca aceitos entre os relogios dos computadores
local NINGUEM = "--------"       -- cid vazio nas mensagens
local CICLO = 8                  -- quadros entre publicacoes (7,5 por segundo; o EMQX aceita 10)
local REENVIO = 45               -- quadros sem confirmacao ate mandar de novo
local PERDA_TESTE = 0            -- (so para teste) % de publicacoes descartadas de proposito

local CONEXOES = 2               -- brokers usados ao mesmo tempo: tudo vai pelos dois (se um perde ou cai, o outro cobre)

local caixa = nil
local conexoes = {}              -- [i] = { sock, recebido, ligado, broker (indice em BROKERS), tentarEm }
for i = 1, CONEXOES do conexoes[i] = { recebido = "", tentarEm = 0, assinados = {} } end
local quadro, pulso, tentarEm = 0, 0, 0
-- Avanco rapido: o jogo roda varias vezes mais rapido e os prazos contados em quadros encurtam.
-- vel = quadros por segundo de verdade / 60 (1 = normal); os prazos sao multiplicados por ele.
local vel, segundoAtual, quadrosNoSegundo, ultimoCiclo = 1, 0, 0, 0
local function Q(n) return math.floor(n * vel) end
local ligadoMqtt = false         -- pelo menos uma conexao ligada
local ultimoEstado, ultimoEnvio, ultimoPing = nil, 0, 0
local pendentes = {}             -- mensagens para o jogo esperando lugar na fila
local cid = nil                  -- codigo deste jogador na rede
local jogadores = {}             -- cid -> { estado, visto, id, conversa }
local ids = {}                   -- id -> cid
local proximoId = 1              -- ids vagos so voltam a ser usados depois de todos os outros
local envio = {}                 -- cid destino -> { seq = proximo numero, fila = mensagens ainda sem confirmacao }
local recep = {}                 -- cid origem -> { esperado = proximo numero, ack = precisa confirmar }
local stats = { env = 0, reenv = 0, rec = 0, dup = 0, fora = 0 }
local ultimoStats = ""
local mapaAtual = nil            -- "ggnn" (hexadecimal) do mapa onde este jogador esta
local mapaVelho = nil            -- mapa de onde acabou de sair (uma ultima publicacao vai para la)
local dupla = nil                -- cid da dupla deste jogador (o jogo diz o id; ver O_DUPLA)
local numeroPacote = 1           -- id dos pedidos de assinatura ao broker

-- Registro em arquivo (emerald_mp_log.txt, na pasta deste script): conexoes, mensagens e o estado
-- da ligacao durante troca/duelo. Se algo travar, mande este arquivo.
local arquivoLog = nil
local pastaScript = ""
pcall(function()
	local fonte = debug.getinfo(1, "S").source or ""
	pastaScript = fonte:match("^@(.*[/\\])") or ""
	arquivoLog = io.open(pastaScript .. "emerald_mp_log.txt", "a")
end)
local function registrar(texto)
	if not arquivoLog then return end
	pcall(function()
		arquivoLog:write(os.date("%H:%M:%S") .. string.format(" [q%d] ", quadro or 0) .. texto .. "\n")
		arquivoLog:flush()
	end)
end
local function aviso(texto)
	console:log("[Multiplayer] " .. texto)
	registrar(texto)
end

local function limparNome(s) return (s:gsub("[^%w%-_]", "")) end
MUNDO = limparNome(MUNDO)

------------------------------------------------------------------------------------------
-- Senha do mundo. Os brokers nao conferem senha por grupo; quem confere e este script:
--   chave  = SHA-256 de MUNDO + SENHA
--   canal  = codigo tirado da chave (o nome do mundo nao aparece na rede)
--   cada publicacao leva hora, contador e uma assinatura (HMAC-SHA-256 com a chave); quem recebe
--   descarta o que nao confere, o que e velho demais e o que ja foi visto (copia reenviada).
-- O conteudo NAO e escondido (nome e posicao do jogador), so protegido contra falsificacao.

local K256 = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}
local function sha256(msg)
	local M = 0xFFFFFFFF
	local h0, h1, h2, h3, h4, h5, h6, h7 = 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
	local n = #msg
	msg = msg .. "\128" .. string.rep("\0", (55 - n) % 64) .. string.pack(">I8", n * 8)
	local w = {}
	for bloco = 1, #msg, 64 do
		for i = 1, 16 do w[i] = string.unpack(">I4", msg, bloco + (i - 1) * 4) end
		for i = 17, 64 do
			local x, y = w[i - 15], w[i - 2]
			local s0 = ((x >> 7) | (x << 25)) ~ ((x >> 18) | (x << 14)) ~ (x >> 3)
			local s1 = ((y >> 17) | (y << 15)) ~ ((y >> 19) | (y << 13)) ~ (y >> 10)
			w[i] = (w[i - 16] + (s0 & M) + w[i - 7] + (s1 & M)) & M
		end
		local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
		for i = 1, 64 do
			local S1 = (((e >> 6) | (e << 26)) ~ ((e >> 11) | (e << 21)) ~ ((e >> 25) | (e << 7))) & M
			local t1 = (h + S1 + ((e & f) ~ (~e & M & g)) + K256[i] + w[i]) & M
			local S0 = (((a >> 2) | (a << 30)) ~ ((a >> 13) | (a << 19)) ~ ((a >> 22) | (a << 10))) & M
			local t2 = (S0 + ((a & b) ~ (a & c) ~ (b & c))) & M
			h, g, f, e, d, c, b, a = g, f, e, (d + t1) & M, c, b, a, (t1 + t2) & M
		end
		h0, h1, h2, h3 = (h0 + a) & M, (h1 + b) & M, (h2 + c) & M, (h3 + d) & M
		h4, h5, h6, h7 = (h4 + e) & M, (h5 + f) & M, (h6 + g) & M, (h7 + h) & M
	end
	return string.pack(">I4I4I4I4I4I4I4I4", h0, h1, h2, h3, h4, h5, h6, h7)
end
local function hex(b) return (b:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end

local CHAVE, CHAVE_DENTRO, CHAVE_FORA, CANAL, T_ESTADO, T_SAIU
local configurado = false        -- ja tem mundo (e senha): pode ligar
local function assinatura(texto)   -- HMAC-SHA-256, 8 primeiros bytes
	return sha256(CHAVE_FORA .. sha256(CHAVE_DENTRO .. texto)):sub(1, 8)
end
-- Canais (topicos MQTT) deste mundo:
--   .../e/<mapa>/<cid>   tudo o que o jogador <cid> publica, no canal do mapa onde ele esta
--   .../s/<cid>          aviso de que a conexao dele caiu
-- Cada jogo ouve so: o mapa onde esta e os vizinhos ligados a ele (".../e/<mapa>/+"), e, onde quer
-- que estejam, a dupla e quem esta conversando com ele (convite, troca, duelo: ".../e/+/<cid>").
-- Assim um mundo com muita gente espalhada nao pesa para ninguem.
-- calcula a chave e os canais a partir de MUNDO e SENHA
local function configurar()
	CHAVE = sha256("emmp-chave|" .. MUNDO .. "|" .. SENHA)
	CHAVE_DENTRO = CHAVE:gsub(".", function(c) return string.char(c:byte() ~ 0x36) end) .. string.rep("\54", 32)
	CHAVE_FORA = CHAVE:gsub(".", function(c) return string.char(c:byte() ~ 0x5c) end) .. string.rep("\92", 32)
	CANAL = hex(sha256("emmp-canal|" .. CHAVE)):sub(1, 16)
	T_ESTADO = PREFIXO .. CANAL .. "/e/"
	T_SAIU = PREFIXO .. CANAL .. "/s/"
	configurado = true
end
local function nomeMapa(grupo, numero) return string.format("%02x%02x", grupo, numero) end

local contador = 0               -- numero das minhas publicacoes (sempre cresce)
local vistos = {}                -- cid -> { contador = ultimo aceito, hora = quando }
local recusadas = { assinatura = 0, relogio = 0 }

local function assinar(corpo)
	contador = contador + 1
	local rodape = string.pack(">I4I4", os.time() & 0xFFFFFFFF, contador)
	return corpo .. rodape .. assinatura(cid .. corpo .. rodape)
end

-- devolve o corpo se a publicacao de `de` e verdadeira e nova; nil se nao
local function conferir(de, carga)
	if #carga < 16 then return nil end
	local corpo, rodape, sinal = carga:sub(1, -17), carga:sub(-16, -9), carga:sub(-8)
	local hora, cont = string.unpack(">I4I4", rodape)
	local v = vistos[de]
	if v and cont <= v.contador then return nil end      -- copia (veio pelo outro broker) ou reenvio antigo
	if assinatura(de .. corpo .. rodape) ~= sinal then
		recusadas.assinatura = recusadas.assinatura + 1
		if recusadas.assinatura == 1 then
			aviso("Chegou mensagem com outra senha (ou falsa) neste mundo: ignorada. Confira se todos usam a mesma SENHA.")
		end
		return nil
	end
	local agora = os.time() & 0xFFFFFFFF
	if math.abs(agora - hora) > TOLERANCIA then
		recusadas.relogio = recusadas.relogio + 1
		if recusadas.relogio == 1 then
			aviso("Mensagem recusada: o relogio de um dos computadores esta errado em mais de 10 minutos. Acerte a hora do Windows.")
		end
		return nil
	end
	vistos[de] = { contador = cont, hora = agora }
	return corpo
end

local function limparVistos()
	local agora = os.time() & 0xFFFFFFFF
	for c, v in pairs(vistos) do
		if agora - v.hora > TOLERANCIA * 2 and not jogadores[c] then vistos[c] = nil end
	end
end

local function novoCid()
	-- semente diferente em cada jogo (dois jogos abertos ao mesmo tempo nao podem ter o mesmo codigo)
	local semente = tonumber(tostring({}):match("0x(%x+)") or "0", 16) or 0
	pcall(function() semente = semente ~ os.time() ~ math.floor(os.clock() * 1000000) end)
	if caixa then
		local nome = emu:readRange(caixa + O_LOCAL + 12, 8)
		for i = 1, #nome do semente = semente * 31 + nome:byte(i) end
	end
	math.randomseed(semente)
	local t = {}
	for i = 1, 8 do t[i] = string.format("%x", math.random(0, 15)) end
	return table.concat(t)
end

local function escrever(endereco, bytes)
	for i = 1, #bytes do emu:write8(endereco + i - 1, bytes:byte(i)) end
end

local function procurarCaixa()
	local mem = emu:readRange(EWRAM, EWRAM_TAM)
	local pos = mem:find(MAGIC, 1, true)
	if not pos then return end
	caixa = EWRAM + pos - 1
	if emu:read8(caixa + O_VERSAO) ~= VERSAO then
		aviso("Esta ROM usa outra versao do multiplayer. Atualize o script e a ROM.")
		caixa = nil
		tentarEm = quadro + 600
	end
end

------------------------------------------------------------------------------------------
-- Lugares da caixa: o jogo mostra ate MP_SLOTS outros jogadores (o numero esta na caixa).
-- Entram so quem esta no mapa atual ou num vizinho, os mais perto primeiro, mais a dupla e quem
-- esta conversando (convite, troca, duelo). Quem ja tem lugar fica nele enquanto estiver por perto;
-- so sai para alguem pelo menos TROCA_MARGEM passos mais perto (assim ninguem fica trocando).

local TROCA_MARGEM = 3
local lugarDe = {}       -- chave do jogador -> lugar (0 em diante)
local escritoLugar = {}  -- lugar -> registro escrito na caixa
local ultimosPresentes = nil

-- mapas vizinhos e o deslocamento de cada um em relacao ao mapa atual
local function lerVizinhos()
	local t = {}
	local n = math.min(emu:read8(caixa + O_NVIZINHOS), 8)
	for i = 0, n - 1 do
		local dx, dy = string.unpack("<i2i2", emu:readRange(caixa + O_DESLOC + i * 4, 4))
		t[#t + 1] = { emu:read8(caixa + O_VIZINHOS + i * 2), emu:read8(caixa + O_VIZINHOS + i * 2 + 1), dx, dy }
	end
	return t
end

-- passos ate o jogador local; nil se nao esta no mapa atual nem num vizinho
local function distanciaReal(estado, meu, viz)
	if not estado or estado:byte(1) == 0 or not meu or meu:byte(1) == 0 then return nil end
	local x, y = string.unpack("<i2i2", estado, 5)
	local mx, my = string.unpack("<i2i2", meu, 5)
	if estado:byte(2) == meu:byte(2) and estado:byte(3) == meu:byte(3) then
		return math.abs(x - mx) + math.abs(y - my)
	end
	for _, v in ipairs(viz) do
		if estado:byte(2) == v[1] and estado:byte(3) == v[2] then
			return math.abs(x + v[3] - mx) + math.abs(y + v[4] - my)
		end
	end
	return nil
end

-- dist: chave -> distancia (so quem pode ter lugar); fixos: chave -> true (nao perde o lugar)
local function arrumarLugares(dist, fixos, n)
	local usados = {}
	for k, v in pairs(lugarDe) do
		if not dist[k] or v >= n then lugarDe[k] = nil else usados[v] = k end
	end
	local novos = {}
	for k in pairs(dist) do
		if not lugarDe[k] then novos[#novos + 1] = k end
	end
	table.sort(novos, function(a, b)
		if dist[a] ~= dist[b] then return dist[a] < dist[b] end
		return tostring(a) < tostring(b)
	end)
	for _, k in ipairs(novos) do
		local livre = nil
		for v = 0, n - 1 do
			if not usados[v] then livre = v break end
		end
		if livre then
			lugarDe[k] = livre
			usados[livre] = k
		else
			local pior = nil
			for k2 in pairs(lugarDe) do
				if not fixos[k2] and (not pior or dist[k2] > dist[pior]) then pior = k2 end
			end
			if pior and dist[k] + TROCA_MARGEM <= dist[pior] then
				local v = lugarDe[pior]
				lugarDe[pior] = nil
				lugarDe[k] = v
				usados[v] = k
			end
		end
	end
end

-- escreve na caixa quem esta em cada lugar (id + 1 e o estado dele) e quem esta na sala
local VAZIO = string.rep("\0", 20)
local function escreverLugares(n, idDe, estadoDe, presentesIds)
	local ocupante = {}
	for k, v in pairs(lugarDe) do ocupante[v] = k end
	for v = 0, n - 1 do
		local k = ocupante[v]
		local estado = k and estadoDe(k)
		local reg = (k and estado and estado:byte(1) ~= 0) and (string.char(idDe(k) + 1) .. estado:sub(2)) or VAZIO
		if escritoLugar[v] ~= reg then
			escrever(caixa + O_LUGARES + v * TAM_ESTADO, reg)
			escritoLugar[v] = reg
		end
	end
	local bits = {}
	for i = 1, 32 do bits[i] = 0 end
	for _, id in ipairs(presentesIds) do
		if id < MAX_IDS then bits[id // 8 + 1] = bits[id // 8 + 1] | (1 << (id % 8)) end
	end
	local pres = string.char(table.unpack(bits))
	if pres ~= ultimosPresentes then
		escrever(caixa + O_PRESENTES, pres)
		ultimosPresentes = pres
	end
end

local function esquecerLugares()
	lugarDe, escritoLugar, ultimosPresentes = {}, {}, nil
end

------------------------------------------------------------------------------------------
-- MQTT 3.1.1 minimo (so QoS 0)

local function tamanho(n)
	local t = {}
	repeat
		local b = n % 128; n = n // 128
		if n > 0 then b = b + 128 end
		t[#t + 1] = string.char(b)
	until n == 0
	return table.concat(t)
end
local function str(s) return string.pack(">s2", s) end
local function pacote(tipo, corpo) return string.char(tipo) .. tamanho(#corpo) .. corpo end

local fecharConexao

local function mandarEm(c, dados)
	if not c.sock then return end
	local n, erro = c.sock:send(dados)
	if not n then fecharConexao(c, erro) end
end

-- publica em todas as conexoes ligadas (quem recebe descarta a copia pelo numero da mensagem)
local function publicar(topico, carga)
	local p = pacote(0x30, str(topico) .. carga)
	for _, c in ipairs(conexoes) do
		if c.ligado then mandarEm(c, p) end
	end
end

-- tira o jogador c da caixa e solta o id dele
local function esquecerJogador(c)
	local j = jogadores[c]
	if j and j.id then ids[j.id] = nil end
	lugarDe[c] = nil
	jogadores[c] = nil
end

local function algumaLigada()
	for _, c in ipairs(conexoes) do
		if c.ligado then return true end
	end
	return false
end

fecharConexao = function(c, motivo, espera)
	if c.sock then
		c.sock:close()
		c.sock = nil
		aviso("Desligado de " .. BROKERS[c.broker][1] .. (motivo and (": " .. tostring(motivo)) or "") .. ".")
	end
	c.ligado = false
	c.recebido = ""
	c.tentarEm = quadro + (espera or 300)
	ligadoMqtt = algumaLigada()
	if ligadoMqtt then return end
	-- caiu tudo: os outros jogadores somem ate ligar de novo
	ultimoEstado = nil
	pendentes = {}
	-- A numeracao com cada um FICA (os outros continuam com a deles): zerar so deste lado fazia as
	-- mensagens seguintes serem descartadas como repetidas. O que estava na fila e de uma conversa que
	-- caiu e sai; como nao se sabe o que dela chegou, a numeracao pula mais de 512 e o outro lado
	-- recomeca pela nova na hora (ver chegouPublicacao), sem esperar as que faltam.
	for _, e in pairs(envio) do
		if #e.fila > 0 then
			e.fila = {}
			e.seq = (e.seq + 1024) % 65536
		end
	end
	for _, r in pairs(recep) do r.guardadas, r.desde = {}, nil end -- (nao confirmadas: vem de novo)
	jogadores, ids = {}, {}
	lugarDe = {}
	if caixa then
		emu:write8(caixa + O_LIGADO, 0)
		escreverLugares(math.min(emu:read8(caixa + O_NLUGARES), 64), nil, nil, {})
	end
end

-- liga a conexao c no proximo broker da lista que a outra conexao nao esteja usando
local falhou = {}                -- broker -> quadro ate quando fica de lado (nao respondeu)

local function ligarConexao(c)
	cid = cid or novoCid()
	local proximo = c.broker or 0
	for tentativa = 1, #BROKERS do
		proximo = proximo % #BROKERS + 1
		local usado = false
		for _, o in ipairs(conexoes) do
			if o ~= c and o.sock and o.broker == proximo then usado = true end
		end
		if not usado and (falhou[proximo] or 0) <= quadro then
			local host, porta = BROKERS[proximo][1], BROKERS[proximo][2]
			local t0 = os.clock()
			local s, erro = socket.connect(host, porta)
			local levou = os.clock() - t0
			if levou > 0.5 then registrar(string.format("conectar em %s levou %.1f s (o jogo fica parado enquanto isso)", host, levou)) end
			c.broker = proximo
			if s then
				c.sock = s
				c.recebido = ""
				c.assinados = {}
				-- CONNECT: sessao limpa + "testamento" (avisa a saida se a conexao cair)
				local usuario, senhaBroker = BROKERS[proximo][3], BROKERS[proximo][4]
				local marcas = 0x06 + (usuario and 0x80 or 0) + (senhaBroker and 0x40 or 0)
				local corpo = str("MQTT") .. string.char(4, marcas) .. string.pack(">I2", 30)
					.. str("emmp-" .. cid) .. str(T_SAIU .. cid) .. str("x")
					.. (usuario and str(usuario) or "") .. (senhaBroker and str(senhaBroker) or "")
				mandarEm(c, pacote(0x10, corpo))
				aviso("Ligando em " .. host .. "...")
				return
			end
			aviso("Broker " .. host .. " nao respondeu (" .. tostring(erro) .. ").")
			falhou[proximo] = quadro + 60 * 60 * 5
			c.tentarEm = quadro + 120 -- (um broker por vez: tentar varios seguidos trava o jogo)
			return
		end
	end
	if not algumaLigada() then
		aviso("Nenhum broker respondeu. Confira a internet ou edite a lista BROKERS no comeco do script. Tento de novo em 10 segundos.")
	end
	c.tentarEm = quadro + 600
end

------------------------------------------------------------------------------------------
-- ids e lugares

local function fixo(j) return j.dupla or (j.conversa and quadro - j.conversa < Q(FIXO)) end

-- o que este jogo deve ouvir agora (conjunto de filtros de topico)
local function assinaturasDesejadas()
	local t = { [T_SAIU .. "+"] = true }
	if mapaAtual then t[T_ESTADO .. mapaAtual .. "/+"] = true end
	if caixa then
		local n = math.min(emu:read8(caixa + O_NVIZINHOS), 8)
		for i = 0, n - 1 do
			t[T_ESTADO .. nomeMapa(emu:read8(caixa + O_VIZINHOS + i * 2), emu:read8(caixa + O_VIZINHOS + i * 2 + 1)) .. "/+"] = true
		end
	end
	for c, j in pairs(jogadores) do
		if fixo(j) then t[T_ESTADO .. "+/" .. c] = true end
	end
	for c, e in pairs(envio) do
		if #e.fila > 0 then t[T_ESTADO .. "+/" .. c] = true end
	end
	return t
end

-- pede ao broker da conexao c o que falta ouvir e cancela o que nao interessa mais
local function sincronizarAssinaturas(c)
	if not c.ligado then return end
	local quero = assinaturasDesejadas()
	local novos, velhos = "", ""
	for filtro in pairs(quero) do
		if not c.assinados[filtro] then novos = novos .. str(filtro) .. "\0"; c.assinados[filtro] = true end
	end
	for filtro in pairs(c.assinados) do
		if not quero[filtro] then velhos = velhos .. str(filtro); c.assinados[filtro] = nil end
	end
	if novos ~= "" then
		numeroPacote = numeroPacote % 65535 + 1
		mandarEm(c, pacote(0x82, string.pack(">I2", numeroPacote) .. novos))
	end
	if velhos ~= "" and c.sock then
		numeroPacote = numeroPacote % 65535 + 1
		mandarEm(c, pacote(0xA2, string.pack(">I2", numeroPacote) .. velhos))
	end
end

-- a dupla (o jogo diz o id): fica sempre ouvida e com lugar; a posicao dela no mapa da regiao vai para o jogo
local function atualizarDupla()
	local v = emu:read8(caixa + O_DUPLA)
	dupla = (v ~= 0) and ids[v - 1] or nil
	for c, j in pairs(jogadores) do j.dupla = (c == dupla) or nil end
	local j = dupla and jogadores[dupla]
	local r = j and j.regiao
	emu:write8(caixa + O_REGIAO_DUPLA, r and r:byte(1) or 0)
	emu:write8(caixa + O_REGIAO_DUPLA + 1, r and r:byte(2) or 0)
end

-- id do jogador c (da um se ainda nao tem); quem conversa com este jogador fica com lugar
local function idDeCid(c)
	if c == cid then return MEU_NUM end
	local j = jogadores[c]
	if not j then j = { visto = quadro }; jogadores[c] = j end
	j.conversa = quadro
	if j.id then return j.id end
	for _ = 1, MAX_IDS - 1 do
		local id = proximoId
		proximoId = proximoId % (MAX_IDS - 1) + 1
		if not ids[id] then
			ids[id] = c
			j.id = id
			return id
		end
	end
	return nil  -- (253 outros no mesmo mundo)
end

local function cidDoId(id)
	if id == MEU_NUM then return cid end
	return ids[id]
end

------------------------------------------------------------------------------------------
-- o que chega da rede

local function chegouEstado(c, carga)
	if c == cid or #carga ~= TAM_ESTADO then return end
	local j = jogadores[c]
	if not j then
		j = {}
		jogadores[c] = j
	end
	j.estado = carga
	j.visto = quadro
	if not j.id then
		local conversa = j.conversa
		idDeCid(c)
		j.conversa = conversa
	end
end

local function chegouSaida(c)
	-- (a numeracao das mensagens com ele fica: se ele voltar, as duas pontas continuam de onde
	-- pararam. Antes ela era zerada so deste lado e as mensagens nunca mais passavam.)
	if jogadores[c] then esquecerJogador(c) end
end

local entregarGuardadas
local function u16(s, p) return s:byte(p) * 256 + s:byte(p + 1) end
local function seqMenor(a, b) local d = (b - a) % 65536 return d ~= 0 and d < 32768 end -- a vem antes de b

-- Cada publicacao de um jogador: estado(20), confirmacoes e mensagens.
--   confirmacoes: quantas(1) e, para cada uma, cid(8) e o proximo numero que se espera receber dele(2)
--   mensagens:    quantas(1) e, para cada uma, destino(8) numero(2) tipo(1) dados(18) e, para
--                 ANSWER e GO, os cids citados nos dados
-- (Estado e mensagens vao juntos porque brokers publicos limitam quantas publicacoes cada um pode
-- fazer por segundo: o EMQX deixa passar so 10/s e descarta o resto sem avisar. Cada mensagem tem
-- numero e confirmacao: a que se perder e mandada de novo, porque troca e duelo nao toleram perda.)
local function entregar(de, tipo, dados, citados)
	local ok = true
	if tipo == MSG_ANSWER and dados[3] ~= 0 then
		local v = (citados[1] ~= NINGUEM) and idDeCid(citados[1]) or nil
		dados[3] = v and (v + 1) or 0
	elseif tipo == MSG_GO then
		for k = 0, 3 do
			if k < dados[1] then
				local v = (citados[k + 1] ~= NINGUEM) and idDeCid(citados[k + 1]) or nil
				if v then dados[3 + k] = v else ok = false end
			end
		end
	end
	local vDe = idDeCid(de)
	if ok and vDe then
		pendentes[#pendentes + 1] = string.char(vDe, tipo) .. string.char(table.unpack(dados))
	end
end

-- entrega, na ordem, as que tinham chegado antes da que faltava
entregarGuardadas = function(de, r)
	while r.guardadas[r.esperado] do
		local g = r.guardadas[r.esperado]
		r.guardadas[r.esperado] = nil
		r.esperado = (r.esperado + 1) % 65536
		stats.rec = stats.rec + 1
		entregar(de, g[1], g[2], g[3])
	end
	if next(r.guardadas) == nil then r.desde = nil end
end

-- A que faltava nao veio em 10 segundos (o outro desistiu dela): pula para a proxima guardada.
local function pularPerdidas()
	local agora = os.time()
	for de, r in pairs(recep) do
		if r.desde and agora - r.desde >= 10 then
			local menor, menorD = nil, 65536
			for seq in pairs(r.guardadas) do
				local d = (seq - r.esperado) % 65536
				if d < menorD then menor, menorD = seq, d end
			end
			if menor then
				registrar(string.format("mensagem %d de %s nao chegou: pula para %d", r.esperado, de, menor))
				r.esperado = menor
				r.desde = os.time()
				entregarGuardadas(de, r)
			else
				r.desde = nil
			end
		end
	end
end

local function chegouPublicacao(de, carga)
	if de == cid or #carga < TAM_ESTADO + 4 then return end
	local estado = carga:sub(1, TAM_ESTADO)
	if estado:byte(1) ~= 0 then
		chegouEstado(de, estado)
	elseif jogadores[de] then
		jogadores[de].visto = quadro     -- fora do mapa (batalha, menu...): continua presente
	end
	if jogadores[de] then jogadores[de].regiao = carga:sub(TAM_ESTADO + 1, TAM_ESTADO + 2) end
	local p = TAM_ESTADO + 3
	local na = carga:byte(p); p = p + 1
	for _ = 1, na do
		if p + 9 > #carga then return end
		if carga:sub(p, p + 7) == cid and envio[de] then
			local espera = u16(carga, p + 8)
			local fila = envio[de].fila
			while #fila > 0 and seqMenor(fila[1].seq, espera) do table.remove(fila, 1) end
		end
		p = p + 10
	end
	if p > #carga then return end
	local n = carga:byte(p); p = p + 1
	for _ = 1, n do
		if p + 28 > #carga then return end
		local para = carga:sub(p, p + 7)
		local seq = u16(carga, p + 8)
		local tipo = carga:byte(p + 10)
		local dados = { carga:byte(p + 11, p + 28) }
		p = p + 29
		local citados = {}
		if tipo == MSG_ANSWER and dados[3] ~= 0 then
			citados[1] = carga:sub(p, p + 7); p = p + 8
		elseif tipo == MSG_GO then
			for k = 0, 3 do citados[k + 1] = carga:sub(p, p + 7); p = p + 8 end
		end
		if para == cid then
			local r = recep[de]
			if not r then r = { esperado = seq, guardadas = {} }; recep[de] = r end -- 1a mensagem: comeca dela
			r.ack = true
			local atras = (r.esperado - seq) % 65536
			local frente = (seq - r.esperado) % 65536
			if seq ~= r.esperado and atras > 512 and frente > 512 then
				-- numeracao desencontrada (um dos dois recomecou): segue a dele
				registrar(string.format("numeracao com %s desencontrada (esperava %d, veio %d): recomeca", de, r.esperado, seq))
				r.esperado = seq
				r.guardadas = {}
				r.desde = nil
			end
			if seq == r.esperado then
				r.esperado = (r.esperado + 1) % 65536
				stats.rec = stats.rec + 1
				entregar(de, tipo, dados, citados)
				entregarGuardadas(de, r)
			elseif seqMenor(seq, r.esperado) or r.guardadas[seq] then
				stats.dup = stats.dup + 1     -- repetida (a confirmacao se perdeu)
			else
				stats.fora = stats.fora + 1   -- passou na frente de uma perdida: guarda ate a perdida chegar
				r.guardadas[seq] = { tipo, dados, citados }
				r.desde = r.desde or os.time()
			end
		end
	end
end

local function tratar(c, tipo, corpo)
	if tipo & 0xF0 == 0x30 then
		local topico, p = string.unpack(">s2", corpo)
		if tipo & 0x06 ~= 0 then p = p + 2 end           -- QoS > 0: pula o id do pacote
		local carga = corpo:sub(p)
		if topico:sub(1, #T_ESTADO) == T_ESTADO then
			local de = topico:sub(-8)                        -- .../e/<mapa>/<cid>
			if #topico == #T_ESTADO + 13 and de ~= cid then
				local corpo = conferir(de, carga)
				if corpo then chegouPublicacao(de, corpo) end
			end
		elseif topico:sub(1, #T_SAIU) == T_SAIU then
			-- a conexao dele com UM broker caiu; ele pode continuar pelo outro: se nao der mais
			-- noticia em 2 segundos, saiu mesmo
			local j = jogadores[topico:sub(#T_SAIU + 1)]
			if j then j.visto = math.min(j.visto or 0, quadro - Q(SUMIU) + Q(120)); j.conversa = nil end
		end
	elseif tipo == 0x20 then
		if corpo:byte(2) ~= 0 then
			fecharConexao(c, "broker recusou (codigo " .. corpo:byte(2) .. ")", 600)
			return
		end
		local primeira = not algumaLigada()
		c.ligado = true
		ligadoMqtt = true
		c.assinados = {}
		sincronizarAssinaturas(c)
		aviso((primeira and "Ligado" or "Ligado tambem") .. " em " .. BROKERS[c.broker][1] .. ". Mundo \"" .. MUNDO
				.. "\" " .. (SENHA ~= "" and "com senha." or "SEM senha."))
	end
end

local function receber(c)
	while c.sock do
		local tem, erro = c.sock:hasdata()
		if erro then fecharConexao(c, erro) return end
		if not tem then break end
		local dados, erro2 = c.sock:receive(4096)
		if dados then
			c.recebido = c.recebido .. dados
		elseif erro2 ~= socket.ERRORS.AGAIN then
			fecharConexao(c, erro2)
			return
		else
			break
		end
	end
	while c.sock and #c.recebido >= 2 do
		local recebido = c.recebido
		local n, mult, i = 0, 1, 2
		while true do
			if i > #recebido then return end
			local b = recebido:byte(i)
			n = n + (b & 0x7F) * mult; mult = mult * 128; i = i + 1
			if b < 128 then break end
			if i > 5 then fecharConexao(c, "dados invalidos do broker") return end
		end
		if #recebido < i - 1 + n then return end
		local tipo = recebido:byte(1)
		local corpo = recebido:sub(i, i - 1 + n)
		c.recebido = recebido:sub(i + n)
		tratar(c, tipo, corpo)
	end
end

------------------------------------------------------------------------------------------
-- o que sai do jogo

local function guardarMensagem(msg)
	local para = cidDoId(msg:byte(1))
	if not para or para == cid then return end
	local tipo = msg:byte(2)
	local reg = msg:sub(2, 20)
	if tipo == MSG_ANSWER and msg:byte(5) ~= 0 then
		reg = reg .. (cidDoId(msg:byte(5) - 1) or NINGUEM)
	elseif tipo == MSG_GO then
		for k = 0, 3 do
			reg = reg .. ((k < msg:byte(3) and cidDoId(msg:byte(5 + k))) or NINGUEM)
		end
	end
	if jogadores[para] then jogadores[para].conversa = quadro end
	local e = envio[para]
	if not e then e = { seq = 0, fila = {} }; envio[para] = e end
	e.fila[#e.fila + 1] = { seq = e.seq, reg = reg, criada = os.time() }
	e.seq = (e.seq + 1) % 65536
end

-- uma publicacao a cada CICLO quadros, no maximo (estado + confirmacoes + mensagens juntos)
local function publicarCiclo(estado)
	if estado:byte(1) ~= 0 then
		local novo = nomeMapa(estado:byte(2), estado:byte(3))
		if mapaAtual and novo ~= mapaAtual then mapaVelho = mapaAtual end
		mapaAtual = novo
	end
	if not mapaAtual then return end                       -- ainda nao entrou no mapa
	local mudou = estado:byte(1) ~= 0 and estado ~= ultimoEstado
	local acks, regs = {}, {}
	for origem, r in pairs(recep) do
		if r.ack and #acks < 20 then
			acks[#acks + 1] = origem .. string.char(r.esperado // 256, r.esperado % 256)
			r.ack = false
		end
	end
	for para, e in pairs(envio) do
		local reenviadas = 0
		-- 30 s sem confirmacao: o outro saiu ou nao recebe mais; desiste (ele pula a que faltar)
		while #e.fila > 0 and os.time() - (e.fila[1].criada or os.time()) > 30 do table.remove(e.fila, 1) end
		for _, m in ipairs(e.fila) do
			if #regs >= 40 then break end
			if not m.quando then
				stats.env = stats.env + 1
				m.quando = quadro
				regs[#regs + 1] = para .. string.char(m.seq // 256, m.seq % 256) .. m.reg
			elseif quadro - m.quando >= Q(REENVIO) and reenviadas < 8 then
				-- sem confirmacao: manda de novo (so as mais antigas; as seguintes o outro ja guardou)
				stats.reenv = stats.reenv + 1
				reenviadas = reenviadas + 1
				m.quando = quadro
				regs[#regs + 1] = para .. string.char(m.seq // 256, m.seq % 256) .. m.reg
			end
		end
	end
	if #regs == 0 and #acks == 0 and not mudou and quadro - ultimoEnvio < Q(120) then return end
	if PERDA_TESTE == 0 or math.random(100) > PERDA_TESTE then
		local regiao = emu:readRange(caixa + O_REGIAO, 2)
		local carga = assinar(estado .. regiao .. string.char(#acks) .. table.concat(acks) .. string.char(#regs) .. table.concat(regs))
		publicar(T_ESTADO .. mapaAtual .. "/" .. cid, carga)
		if mapaVelho then
			-- mudou de mapa: avisa tambem quem ficou no mapa anterior (la ele some na hora)
			publicar(T_ESTADO .. mapaVelho .. "/" .. cid, carga)
			mapaVelho = nil
		end
	end
	if estado:byte(1) ~= 0 then ultimoEstado = estado end
	ultimoEnvio = quadro
end

-- de tempos em tempos, na janela de Scripting: como esta a troca de mensagens (diagnostico)
local function mostrarStats()
	local t = string.format("mensagens: enviadas %d, reenviadas %d, recebidas %d, repetidas %d, fora de ordem %d",
		stats.env, stats.reenv, stats.rec, stats.dup, stats.fora)
	if t ~= ultimoStats then
		aviso(t)
		ultimoStats = t
	elseif caixa and emu:read8(caixa + O_DEBUG) == 1 then
		registrar(t)
	end
end

-- quem sumiu sai; os outros disputam os lugares da caixa
local function idDe(c) return jogadores[c].id end
local function estadoDe(c) return jogadores[c].estado end
local function presentesIds()
	local t = {}
	for _, j in pairs(jogadores) do
		if j.id then t[#t + 1] = j.id end
	end
	return t
end

local function arrumar()
	for c, j in pairs(jogadores) do
		if quadro - (j.visto or 0) > Q(SUMIU) and (j.dupla or not fixo(j)) then chegouSaida(c) end
	end
	local meu = emu:readRange(caixa + O_LOCAL, TAM_ESTADO)
	local viz = lerVizinhos()
	local dist, fixos = {}, {}
	for c, j in pairs(jogadores) do
		if j.id and j.estado then
			local x = distanciaReal(j.estado, meu, viz)
			if fixo(j) then
				fixos[c] = true
				if j.dupla then x = -1 elseif not x then x = 1e6 end
			end
			dist[c] = x
		end
	end
	local n = math.min(emu:read8(caixa + O_NLUGARES), 64)
	arrumarLugares(dist, fixos, n)
	escreverLugares(n, idDe, estadoDe, presentesIds())
end

local ultimoDebug = ""
local function emLigacao()
	return caixa and emu:read8(caixa + O_DEBUG) == 1
end

local function registrarLigacao()
	local d = emu:readRange(caixa + O_DEBUG, 16)
	if d:byte(1) ~= 1 and ultimoDebug == "" then return end
	local t = string.format("ligacao: ativa=%d estado=%d blocos=%x filas=%d/%d flags=%x tela=%02x%02x%02x%02x silencio=%d cedo=%d link=%d recebidos=%d",
		d:byte(1), d:byte(2), d:byte(3), d:byte(4), d:byte(5), d:byte(6), d:byte(10), d:byte(9), d:byte(8), d:byte(7),
		d:byte(11) + d:byte(12) * 256, d:byte(13), d:byte(14), d:byte(15) + d:byte(16) * 256)
	if t ~= ultimoDebug then
		registrar(t)
		ultimoDebug = (d:byte(1) == 1) and t or ""
	end
end

local pedirMundo

local function aCadaQuadro()
	quadro = quadro + 1
	if not configurado then
		if quadro % 1800 == 0 then pedirMundo() end   -- lembra de novo a cada 30 segundos
		return
	end

	if quadro % 60 == 0 or (not caixa and quadro >= tentarEm and quadro % 30 == 1) then
		if not caixa or emu:readRange(caixa, #MAGIC) ~= MAGIC then
			caixa = nil
			procurarCaixa()
		end
	end
	if not caixa then return end

	pulso = (pulso + 1) % 256
	emu:write8(caixa + O_PULSO, pulso)

	-- velocidade de verdade do emulador (avanco rapido), medida a cada segundo do relogio
	quadrosNoSegundo = quadrosNoSegundo + 1
	local seg = os.time()
	if seg ~= segundoAtual then
		if segundoAtual ~= 0 then
			local novo = math.max(1, quadrosNoSegundo / 60)
			if math.abs(novo - vel) >= 0.5 then
				registrar(string.format("velocidade do jogo: %.1fx", novo))
			end
			vel = novo
		end
		segundoAtual = seg
		quadrosNoSegundo = 0
	end
	emu:write8(caixa + O_VEL, math.min(20, math.floor(vel + 0.5)))
	-- hora do computador: dia e noite iguais para todos online (o jogo usa quando esta ligado)
	if quadro % 30 == 0 then
		local t = os.date("*t")
		emu:write8(caixa + O_VEL + 1, t.hour)
		emu:write8(caixa + O_VEL + 2, t.min)
		emu:write8(caixa + O_VEL + 3, math.min(59, t.sec))
		emu:write8(caixa + O_VEL + 4, 1)
		emu:write8(caixa + O_VEL + 5, (t.wday or 1) - 1)
	end

	for _, c in ipairs(conexoes) do
		-- no meio de troca/duelo, com uma conexao ligada, nao tenta religar a outra (pode demorar)
		if not c.sock and quadro >= c.tentarEm and not (ligadoMqtt and emLigacao()) then ligarConexao(c) end
		if c.sock then receber(c) end
	end
	if quadro % 30 == 0 then registrarLigacao() end
	if not ligadoMqtt then
		emu:write8(caixa + O_LIGADO, 0)
		return
	end

	emu:write8(caixa + O_MEU_NUM, MEU_NUM)
	emu:write8(caixa + O_LIGADO, 1)

	if quadro - ultimoPing >= Q(60 * 20) then
		for _, c in ipairs(conexoes) do
			if c.ligado then mandarEm(c, string.char(0xC0, 0)) end
		end
		ultimoPing = quadro
	end
	if quadro % 10 == 5 then
		arrumar()
	else
		escreverLugares(math.min(emu:read8(caixa + O_NLUGARES), 64), idDe, estadoDe, presentesIds())
	end
	if quadro % 3600 == 0 then limparVistos() end
	if quadro % 10 == 0 then
		atualizarDupla()
		for _, c in ipairs(conexoes) do sincronizarAssinaturas(c) end
	end
	if not ligadoMqtt then return end

	local fim = emu:read8(caixa + O_SAI_FIM)
	local ini = emu:read8(caixa + O_SAI_INI)
	if fim < FILA and ini < FILA then
		while ini ~= fim do
			guardarMensagem(emu:readRange(caixa + O_SAIDA + ini * TAM_MSG, TAM_MSG))
			ini = (ini + 1) % FILA
		end
		emu:write8(caixa + O_SAI_INI, ini)
	end
	if quadro - ultimoCiclo >= Q(CICLO) then
		ultimoCiclo = quadro
		publicarCiclo(emu:readRange(caixa + O_LOCAL, TAM_ESTADO))
		pularPerdidas()
	end
	if quadro % 600 == 0 or (quadro % 120 == 0 and emLigacao()) then mostrarStats() end

	if #pendentes > 0 then
		local efim = emu:read8(caixa + O_ENT_FIM)
		local eini = emu:read8(caixa + O_ENT_INI)
		if efim < FILA and eini < FILA then
			while #pendentes > 0 and (efim + 1) % FILA ~= eini do
				escrever(caixa + O_ENTRADA + efim * TAM_MSG, table.remove(pendentes, 1))
				efim = (efim + 1) % FILA
			end
			emu:write8(caixa + O_ENT_FIM, efim)
		end
	end
end

callbacks:add("frame", function()
	if not emu then return end
	local ok, erro = pcall(aCadaQuadro)
	if not ok then console:error("[Multiplayer] erro no script: " .. tostring(erro)) end
end)

------------------------------------------------------------------------------------------
-- mundo e senha: escritos no comeco do script, guardados no arquivo, ou perguntados

local ARQUIVO_MUNDO = "emerald_mp_mundo.txt"

pedirMundo = function()
	console:log("[Multiplayer] ============================================================")
	console:log("[Multiplayer] Em que MUNDO voce quer entrar? Digite na linha de baixo desta")
	console:log("[Multiplayer] janela e aperte Enter (com as aspas):")
	console:log("[Multiplayer]        entrar(\"nome-do-mundo\", \"senha\")")
	console:log("[Multiplayer] Combine o nome e a senha com seus amigos: todos digitam igual.")
	console:log("[Multiplayer] ============================================================")
end

-- Comando para digitar na janela de Scripting: entra (ou troca) de mundo e guarda para a proxima vez.
function entrar(mundo, senha)
	local nome = limparNome(tostring(mundo or ""))
	if nome == "" then
		console:log("[Multiplayer] Faltou o nome do mundo. Exemplo: entrar(\"turma\", \"segredo\")")
		return
	end
	if nome ~= tostring(mundo) then
		console:log("[Multiplayer] O nome do mundo so pode ter letras sem acento, numeros, - e _ : ficou \"" .. nome .. "\".")
	end
	MUNDO = nome
	SENHA = tostring(senha or "")
	for _, c in ipairs(conexoes) do
		if c.sock then fecharConexao(c, "trocando de mundo", 0) end
		c.tentarEm = 0
	end
	vistos = {}
	configurar()
	local guardou = pcall(function()
		local f = assert(io.open(pastaScript .. ARQUIVO_MUNDO, "w"))
		f:write(MUNDO .. "\n" .. SENHA .. "\n")
		f:close()
	end)
	aviso("Mundo \"" .. MUNDO .. "\" " .. (SENHA ~= "" and "com senha" or "SEM senha")
		.. (guardou and ". Guardado: nao pergunto de novo (para trocar, digite entrar(...) outra vez)." or ". Nao consegui guardar: vou perguntar de novo na proxima vez."))
end

if MUNDO ~= "" then
	configurar()
	aviso("Script carregado. Mundo \"" .. MUNDO .. "\" (escrito no script).")
else
	pcall(function()
		local f = io.open(pastaScript .. ARQUIVO_MUNDO, "r")
		if not f then return end
		MUNDO = limparNome(f:read("l") or "")
		SENHA = f:read("l") or ""
		f:close()
	end)
	if MUNDO ~= "" then
		configurar()
		aviso("Script carregado. Mundo \"" .. MUNDO .. "\" " .. (SENHA ~= "" and "com senha" or "SEM senha")
			.. " (guardado da outra vez; para trocar, digite entrar(\"mundo\", \"senha\")).")
	else
		console:log("[Multiplayer] Script carregado.")
		pedirMundo()
	end
end
