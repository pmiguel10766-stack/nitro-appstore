-- name: NINA
-- desc: Chatbot didatico de Markov (aprende com seus textos)
-- ver: 1.3
-- LIMITES:
-- - Nao e uma IA de verdade: nao entende o significado. Gera frases pela ordem das palavras que aprendeu.
-- - Aprende so com o que esta em /Download/nina/ e com o que voce digita.
-- - Tudo fica salvo em arquivos .txt locais, sem internet.

-- Caminhos e limites de seguranca/desempenho
local DIR_BASE = "/Download/nina"
local DIR_TREINO = "/Download/nina/treino"
local ARQ_MEMORIA = "/Download/nina/memoria.txt"

local MAX_ARQUIVOS_TREINO = 40
local MAX_BYTES_TREINO = 16384   -- 16 KB por arquivo de treino
local MAX_FRASES_MEMORIA = 300   -- limite de frases em memoria.txt
local MAX_BYTES_MEMORIA = 61440  -- 60 KB maximos em memoria.txt
local MAX_PALAVRAS_RESPOSTA = 20

-- Semente fixa (so para testes repetiveis). false = respostas variam a cada mensagem.
local SEMENTE_DEMO = false

-- Moderacao simples: palavras bloqueadas nao entram na memoria nem nas respostas
local BLOQUEADAS = {
  idiota = true,
  burro = true,
  burra = true,
  otario = true,
  otaria = true,
  imbecil = true,
  estupido = true,
  estupida = true,
  babaca = true,
  trouxa = true,
  palhaco = true,
  lixo = true,
  inutil = true,
  nojento = true,
  maldito = true,
  maldita = true,
}

-- Estado interno local (nenhuma variavel global)
local estado = {
  carregado = false,
  proximo = {},       -- grafo de Markov: proximo[palavra] = { prox1, prox2, ... }
  inicios = {},       -- palavras que comecam frases no treino/memoria
  totalPalavras = 0,  -- quantidade de palavras distintas no grafo
  memoria = {},       -- linhas salvas em memoria.txt
  memoriaBytes = 0,   -- tamanho atual de memoria.txt (evita concatenar tudo a cada envio)
  historico = {},     -- mensagens exibidas na tela: { autor, texto }
  entrada = "",       -- texto atual no campo de digitacao
  interacoes = 0,     -- contador usado na semente da aleatoriedade
  ultimaInicial = "-",
  status = "",
  statusCor = "dim",
  mostrouIntro = false,
}

-- Converte argumentos de comando (string ou tabela) em texto simples
local function normalizarArgs(args)
  if type(args) == "table" then
    return table.concat(args, " ")
  elseif type(args) == "string" then
    return args
  end
  return ""
end

-- Remove espacos extras e quebras de linha para guardar uma frase por linha
local function limparLinha(texto)
  local limpo = texto:gsub("[\r\n\t]+", " ")
  limpo = limpo:gsub("%s+", " ")
  limpo = limpo:gsub("^%s+", ""):gsub("%s+$", "")
  return limpo
end

-- ETAPA 1: TOKENIZACAO
-- Separa o texto em palavras (letras e numeros) em minusculas, ignorando
-- palavras de 1 caractere, e preserva pontuacao terminal (., !, ?).
local function tokenizar(texto)
  local tokens = {}
  local minusculo = texto:lower()
  local i = 1
  local n = #minusculo
  while i <= n do
    local s, e = minusculo:find("^[a-z0-9]+", i)
    if s then
      local palavra = minusculo:sub(s, e)
      if #palavra >= 2 then
        tokens[#tokens + 1] = palavra
      end
      i = e + 1
    else
      local ch = minusculo:sub(i, i)
      if ch == "." or ch == "!" or ch == "?" then
        tokens[#tokens + 1] = ch
      end
      i = i + 1
    end
  end
  return tokens
end

-- Extrai apenas as palavras validas (>= 2 caracteres) de um texto
local function extrairPalavras(texto)
  local palavras = {}
  for p in texto:lower():gmatch("[a-z0-9]+") do
    if #p >= 2 then
      palavras[#palavras + 1] = p
    end
  end
  return palavras
end

-- Verifica se alguma palavra do texto esta na lista de moderacao
local function contemBloqueada(palavras)
  for i = 1, #palavras do
    if BLOQUEADAS[palavras[i]] then
      return true
    end
  end
  return false
end

-- ETAPA 2: CONSTRUCAO DO GRAFO (CADEIA DE MARKOV DE ORDEM 1)
-- Para cada par consecutivo (a, b), adiciona b em proximo[a].
-- Repeticoes aumentam o peso estatistico das combinacoes mais frequentes.
local function adicionarAresta(a, b)
  local lista = estado.proximo[a]
  if not lista then
    lista = {}
    estado.proximo[a] = lista
    estado.totalPalavras = estado.totalPalavras + 1
  end
  lista[#lista + 1] = b
end

local function indexarTexto(texto)
  for linha in texto:gmatch("[^\r\n]+") do
    local tokens = tokenizar(linha)
    local anterior = nil
    local inicioFrase = true

    for i = 1, #tokens do
      local tok = tokens[i]
      if tok == "." or tok == "!" or tok == "?" then
        if anterior then
          adicionarAresta(anterior, tok)
        end
        anterior = nil
        inicioFrase = true
      elseif BLOQUEADAS[tok] then
        -- Ignora palavra bloqueada e quebra a ligacao para nao sugeri-la
        anterior = nil
        inicioFrase = true
      else
        if inicioFrase then
          estado.inicios[#estado.inicios + 1] = tok
          inicioFrase = false
        end
        if anterior then
          adicionarAresta(anterior, tok)
        end
        anterior = tok
      end
    end

    -- Fecha a frase no fim da linha para permitir parada natural na caminhada
    if anterior then
      adicionarAresta(anterior, ".")
    end
  end
end

-- ETAPA 3: MEMORIA E CARREGAMENTO DE ARQUIVOS
-- Garante pastas, le ate 40 arquivos de treino (max 16 KB cada) e memoria.txt.
-- O grafo nunca e salvo pronto: e sempre reconstruido a partir dos textos.
local function garantirPastas(nitro)
  nitro.mkdir(DIR_BASE)
  nitro.mkdir(DIR_TREINO)
end

local function carregarTudo(nitro)
  garantirPastas(nitro)

  estado.proximo = {}
  estado.inicios = {}
  estado.totalPalavras = 0
  estado.memoria = {}
  estado.memoriaBytes = 0

  -- 1. Ler arquivos de treino em /Download/nina/treino/*.txt
  local arquivos = nitro.listDir(DIR_TREINO)
  local lidos = 0
  if type(arquivos) == "table" then
    for i = 1, #arquivos do
      if lidos >= MAX_ARQUIVOS_TREINO then
        break
      end
      local nome = arquivos[i]
      if type(nome) == "string" then
        nome = nome:gsub("/$", "")
        if nome:lower():sub(-4) == ".txt" then
          local conteudo = nitro.readFile(DIR_TREINO .. "/" .. nome)
          if type(conteudo) == "string" and #conteudo > 0 then
            if #conteudo > MAX_BYTES_TREINO then
              conteudo = conteudo:sub(1, MAX_BYTES_TREINO)
            end
            indexarTexto(conteudo)
            lidos = lidos + 1
          end
        end
      end
    end
  end

  -- 2. Ler memoria das conversas em /Download/nina/memoria.txt
  local memTexto = nitro.readFile(ARQ_MEMORIA)
  if type(memTexto) == "string" and #memTexto > 0 then
    for linha in memTexto:gmatch("[^\r\n]+") do
      local limpa = limparLinha(linha)
      if #limpa > 0 then
        local palavras = extrairPalavras(limpa)
        if #palavras >= 3 and not contemBloqueada(palavras) then
          estado.memoria[#estado.memoria + 1] = limpa
          estado.memoriaBytes = estado.memoriaBytes + #limpa + 1
          indexarTexto(limpa)
        end
      end
    end
  end

  estado.carregado = true
  return lidos
end

local function garantirCarregado(nitro)
  if not estado.carregado then
    carregarTudo(nitro)
  end
end

-- Aprendizado continuo: valida moderacao, tamanho minimo e repeticao antes de gravar
local function aprenderFrase(texto, nitro)
  garantirCarregado(nitro)
  local limpa = limparLinha(texto)
  if #limpa == 0 then
    return false, "frase vazia"
  end

  local palavras = extrairPalavras(limpa)

  -- Moderacao: nao grava frases com palavras bloqueadas
  if contemBloqueada(palavras) then
    return false, "palavra bloqueada"
  end

  -- Nao grava frases com menos de 3 palavras
  if #palavras < 3 then
    return false, "use pelo menos 3 palavras"
  end

  -- Nao grava frases que sejam apenas repeticao de uma unica palavra
  local vistas = {}
  local distintas = 0
  for i = 1, #palavras do
    local p = palavras[i]
    if not vistas[p] then
      vistas[p] = true
      distintas = distintas + 1
    end
  end
  if distintas <= 1 then
    return false, "apenas repeticao"
  end

  -- Limite de 60 KB: conta o tamanho acumulado em vez de concatenar tudo
  local novoTamanho = estado.memoriaBytes + #limpa + 1
  if novoTamanho > MAX_BYTES_MEMORIA then
    return false, "memoria cheia (60 KB)"
  end

  -- Mantem no maximo 300 frases, descartando as mais antigas
  while #estado.memoria >= MAX_FRASES_MEMORIA do
    local removida = table.remove(estado.memoria, 1)
    estado.memoriaBytes = estado.memoriaBytes - #removida - 1
  end
  estado.memoria[#estado.memoria + 1] = limpa
  estado.memoriaBytes = estado.memoriaBytes + #limpa + 1

  -- Adiciona ao grafo imediatamente e persiste em memoria.txt
  indexarTexto(limpa)
  garantirPastas(nitro)
  nitro.writeFile(ARQ_MEMORIA, table.concat(estado.memoria, "\n"))
  return true, "Aprendido."
end

-- Apaga memoria.txt e reconstroi o grafo somente com os textos de treino
local function esquecerTudo(nitro)
  garantirPastas(nitro)
  nitro.writeFile(ARQ_MEMORIA, "")
  estado.memoria = {}
  estado.memoriaBytes = 0
  carregarTudo(nitro)
end

-- ETAPA 4: CAMINHADA NO GRAFO (GERACAO DA RESPOSTA)
-- Escolhe a palavra inicial a partir da mensagem do usuario (ou dos inicios do treino)
-- e caminha aleatoriamente pelas proximas palavras ate parar.
local function gerarResposta(mensagemUsuario)
  if estado.totalPalavras == 0 or #estado.inicios == 0 then
    estado.ultimaInicial = "-"
    return "Ainda nao aprendi textos. Digite frases ou coloque arquivos .txt em /Download/nina/treino/."
  end

  -- Semente: fixa so no modo demo; caso contrario muda com a mensagem e o contador
  estado.interacoes = estado.interacoes + 1
  if SEMENTE_DEMO then
    math.randomseed(estado.interacoes)
  else
    math.randomseed(estado.interacoes * 31 + #(mensagemUsuario or "") * 7 + estado.totalPalavras)
  end

  -- Escolhe palavra inicial a partir da mensagem do usuario se existir no grafo
  local palavrasMsg = extrairPalavras(mensagemUsuario or "")
  local candidatas = {}
  for i = 1, #palavrasMsg do
    local p = palavrasMsg[i]
    if not BLOQUEADAS[p] and estado.proximo[p] and #estado.proximo[p] > 0 then
      candidatas[#candidatas + 1] = p
    end
  end

  local atual
  if #candidatas > 0 then
    atual = candidatas[math.random(#candidatas)]
  else
    atual = estado.inicios[math.random(#estado.inicios)]
  end

  estado.ultimaInicial = atual

  -- Caminhada de ordem 1: ate 20 palavras, palavra sem sucessora ou sinal terminal
  local geradas = { atual }
  for _ = 1, MAX_PALAVRAS_RESPOSTA - 1 do
    local opcoes = estado.proximo[atual]
    if not opcoes or #opcoes == 0 then
      break
    end
    local prox = opcoes[math.random(#opcoes)]
    if prox == "." or prox == "!" or prox == "?" then
      break
    end
    if BLOQUEADAS[prox] then
      break
    end
    geradas[#geradas + 1] = prox
    atual = prox
  end

  -- Formata: primeira letra maiuscula e ponto final
  local frase = table.concat(geradas, " ")
  frase = frase:sub(1, 1):upper() .. frase:sub(2) .. "."
  return frase
end

-- Quebra um texto em linhas que cabem na largura da janela (largura minima 2)
local function quebrarLinhas(texto, largura)
  local linhas = {}
  if largura < 2 then
    largura = 2
  end
  local restante = texto
  while #restante > largura do
    local corte = largura
    local espaco = restante:sub(1, largura):match(".*()%s")
    if espaco and espaco > 1 then
      corte = espaco - 1
      linhas[#linhas + 1] = restante:sub(1, corte)
      restante = restante:sub(espaco + 1)
    else
      linhas[#linhas + 1] = restante:sub(1, corte)
      restante = restante:sub(corte + 1)
    end
  end
  linhas[#linhas + 1] = restante
  return linhas
end

local function adicionarHistorico(autor, texto)
  estado.historico[#estado.historico + 1] = {
    autor = autor,
    texto = texto,
  }
  while #estado.historico > 60 do
    table.remove(estado.historico, 1)
  end
end

local function prepararIntroducao()
  if not estado.mostrouIntro then
    estado.mostrouIntro = true
    adicionarHistorico("info", "NINA aprende com os textos em /Download/nina/ e com voce.")
    adicionarHistorico("info", "Ela gera frases pela ordem das palavras (cadeia de Markov).")
    adicionarHistorico("info", "Limite: nao entende significado, apenas combina palavras.")
  end
end

-- Envia a mensagem digitada, tenta aprender e gera a resposta da NINA
local function enviarMensagem(nitro)
  local texto = limparLinha(estado.entrada)
  estado.entrada = ""
  if #texto == 0 then
    return
  end

  adicionarHistorico("voce", "Voce: " .. texto)

  local ok, motivo = aprenderFrase(texto, nitro)
  if ok then
    estado.status = "Frase aprendida"
    estado.statusCor = "ok"
  else
    estado.status = "Nao salvo: " .. motivo
    estado.statusCor = "warn"
  end

  local resposta = gerarResposta(texto)
  adicionarHistorico("nina", "NINA: " .. resposta)
end

-- Definicao do aplicativo para o Nitro OS
return {
  title = "NINA",
  w = 60,
  h = 20,

  body = function(self, nitro)
    garantirCarregado(nitro)
    prepararIntroducao()

    local w = self.w or 60
    local h = self.h or 20
    local c = nitro.colors
    -- nitro.put/rect usam coordenadas da TELA: soma a posicao da janela
    local ox, oy = self.x or 1, self.y or 1

    nitro.rect(ox, oy, w, h, c.bg)

    -- Linha 1: cabecalho com nome e contadores didaticos
    nitro.rect(ox, oy, w, 1, c.panel)
    nitro.put(ox + 1, oy, "NINA", c.accent, c.panel, 10)
    local resumo = "Frases:" .. tostring(#estado.memoria) .. " Palavras:" .. tostring(estado.totalPalavras)
    local posResumo = w - #resumo
    if posResumo < 8 then
      posResumo = 8
    end
    nitro.put(ox + posResumo, oy, resumo, c.text, c.panel, w - posResumo + 1)

    -- Linha 2: botoes de acao e status curto
    nitro.rect(ox, oy + 1, w, 1, c.bg)
    nitro.put(ox + 1, oy + 1, "[Esquecer tudo]", c.err, c.panel, 15)
    nitro.put(ox + 17, oy + 1, "[Recarregar treino]", c.accent, c.panel, 19)
    if #estado.status > 0 then
      local corStatus = c[estado.statusCor] or c.dim
      nitro.put(ox + 37, oy + 1, estado.status, corStatus, c.bg, w - 37)
    end

    -- Linhas 3 ate h-2: area de conversa com quebra de linha automatica
    local inicioChat = oy + 2
    local fimChat = oy + h - 3
    local alturaChat = fimChat - inicioChat + 1
    local larguraChat = w - 2

    local linhasVisiveis = {}
    for i = 1, #estado.historico do
      local item = estado.historico[i]
      local cor = c.text
      if item.autor == "voce" then
        cor = c.ok
      elseif item.autor == "info" then
        cor = c.dim
      end
      local quebradas = quebrarLinhas(item.texto, larguraChat)
      for j = 1, #quebradas do
        linhasVisiveis[#linhasVisiveis + 1] = { texto = quebradas[j], cor = cor }
      end
    end

    local comeco = #linhasVisiveis - alturaChat + 1
    if comeco < 1 then
      comeco = 1
    end
    local y = inicioChat
    for i = comeco, #linhasVisiveis do
      if y > fimChat then
        break
      end
      nitro.put(ox + 1, y, linhasVisiveis[i].texto, linhasVisiveis[i].cor, c.bg, larguraChat)
      y = y + 1
    end

    -- Linha h-1: campo de entrada de texto
    local yInput = oy + h - 2
    nitro.rect(ox, yInput, w, 1, c.panel)
    nitro.put(ox + 1, yInput, ">", c.accent, c.panel, 1)
    local maxVisivel = w - 5
    local textoInput = estado.entrada
    if #textoInput > maxVisivel then
      textoInput = textoInput:sub(#textoInput - maxVisivel + 1)
    end
    nitro.put(ox + 3, yInput, textoInput .. "_", c.text, c.panel, maxVisivel + 1)

    -- Linha h: rodape didatico mostrando a palavra inicial e tamanho do grafo
    local rodape
    if estado.ultimaInicial ~= "-" then
      rodape = "Inicio: " .. estado.ultimaInicial .. " | Grafo: " .. tostring(estado.totalPalavras) .. " palavras | Esc: sair"
    else
      rodape = "Digite e aperte Enter | Grafo: " .. tostring(estado.totalPalavras) .. " palavras | Esc: sair"
    end
    nitro.rect(ox, oy + h - 1, w, 1, c.bg)
    nitro.put(ox + 1, oy + h - 1, rodape, c.dim, c.bg, w - 2)
  end,

  onKey = function(self, char, code, nitro)
    garantirCarregado(nitro)

    -- Esc fecha a janela
    if code == 1 or char == 27 then
      return false
    end

    -- Enter envia a mensagem
    if code == 28 or char == 13 or char == 10 then
      enviarMensagem(nitro)
      return true
    end

    -- Backspace apaga o ultimo caractere
    if code == 14 or char == 8 then
      if #estado.entrada > 0 then
        estado.entrada = estado.entrada:sub(1, #estado.entrada - 1)
      end
      return true
    end

    -- Aceita apenas caracteres ASCII imprimiveis
    local byteVal = nil
    if type(char) == "number" then
      byteVal = char
    elseif type(char) == "string" and #char == 1 then
      byteVal = char:byte(1)
    end

    if byteVal and byteVal >= 32 and byteVal <= 126 then
      if #estado.entrada < 200 then
        estado.entrada = estado.entrada .. string.char(byteVal)
      end
    end

    return true
  end,

  onTouch = function(self, x, y, nitro)
    garantirCarregado(nitro)
    -- o clique vem em coordenadas da TELA: converte para posicao dentro da janela
    local rx = x - (self.x or 1) + 1
    local ry = y - (self.y or 1) + 1

    if ry == 2 then
      -- Botao [Esquecer tudo]
      if rx >= 2 and rx <= 16 then
        esquecerTudo(nitro)
        estado.ultimaInicial = "-"
        estado.status = "Memoria apagada"
        estado.statusCor = "warn"
        adicionarHistorico("info", "Memoria apagada. Grafo reconstruido apenas com o treino.")
        return true
      end

      -- Botao [Recarregar treino]
      if rx >= 18 and rx <= 36 then
        local lidos = carregarTudo(nitro)
        estado.status = "Treino: " .. tostring(lidos) .. " arq."
        estado.statusCor = "ok"
        adicionarHistorico("info", "Treino recarregado (" .. tostring(lidos) .. " arquivos, " .. tostring(estado.totalPalavras) .. " palavras).")
        return true
      end
    end

    return true
  end,

  commands = {
    -- /nina fala <texto>: responde no Terminal sem abrir a janela
    fala = function(args, nitro)
      garantirCarregado(nitro)
      local texto = normalizarArgs(args)
      return gerarResposta(texto)
    end,

    -- /nina ensina <texto>: aprende no Terminal com as mesmas regras de moderacao
    ensina = function(args, nitro)
      garantirCarregado(nitro)
      local texto = normalizarArgs(args)
      local ok, msg = aprenderFrase(texto, nitro)
      if ok then
        return "Aprendido."
      end
      return "Nao aprendido: " .. msg .. "."
    end,

    -- /nina recarrega: le de novo os arquivos de /Download/nina/treino/
    recarrega = function(args, nitro)
      local lidos = carregarTudo(nitro)
      return "Treino recarregado: " .. tostring(lidos) .. " arquivo(s), " .. tostring(estado.totalPalavras) .. " palavras."
    end,

    -- /nina esquece: apaga memoria.txt e mantem so o treino
    esquece = function(args, nitro)
      esquecerTudo(nitro)
      return "Memoria apagada. Grafo com " .. tostring(estado.totalPalavras) .. " palavras (so o treino)."
    end,

    -- /nina status: mostra os numeros do grafo e da memoria
    status = function(args, nitro)
      garantirCarregado(nitro)
      return "Palavras no grafo: " .. tostring(estado.totalPalavras) .. " | Frases na memoria: " .. tostring(#estado.memoria) .. " | Memoria: " .. tostring(estado.memoriaBytes) .. " bytes"
    end,
  },
}
