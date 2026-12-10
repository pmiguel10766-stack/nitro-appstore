-- name: NINA
-- desc: Chatbot didatico de Markov (aprende com seus textos)
-- ver: 2.0
-- LIMITES:
-- - Nao e uma IA de verdade: nao entende o significado. Gera frases pela ordem das palavras que aprendeu.
-- - Aprende so com o que esta em /Download/nina/ e com o que voce digita.
-- - Tudo fica salvo em arquivos .txt locais, sem internet.

local DIR_BASE = "/Download/nina"
local DIR_TREINO = "/Download/nina/treino"
local ARQ_MEMORIA = "/Download/nina/memoria.txt"

local MAX_ARQUIVOS_TREINO = 40
local MAX_BYTES_TREINO = 16384
local MAX_FRASES_MEMORIA = 300
local MAX_BYTES_MEMORIA = 61440
local MAX_PALAVRAS_RESPOSTA = 20

local SEMENTE_DEMO = false

-- Paleta estilo IA (Gemini / ChatGPT Dark)
local PAL = {
  bg         = 0x0B0F19,
  sidebar    = 0x111827,
  header     = 0x0F172A,
  card       = 0x161F30,
  userBubble = 0x1D4ED8,
  inputBg    = 0x1E293B,
  btnBg      = 0x1F2937,
  btnDanger  = 0x3F1D24,
  border     = 0x334155,
  accent     = 0x38BDF8,
  sparkle    = 0xA78BFA,
  ok         = 0x34D399,
  warn       = 0xFBBF24,
  err        = 0xF87171,
  text       = 0xF8FAFC,
  dim        = 0x94A3B8,
}

local BLOQUEADAS = {
  idiota = true, burro = true, burra = true, otario = true, otaria = true,
  imbecil = true, estupido = true, estupida = true, babaca = true, trouxa = true,
  palhaco = true, lixo = true, inutil = true, nojento = true, maldito = true, maldita = true,
}

local estado = {
  carregado = false,
  proximo = {},
  inicios = {},
  totalPalavras = 0,
  memoria = {},
  memoriaBytes = 0,
  historico = {},
  entrada = "",
  interacoes = 0,
  ultimaInicial = "-",
  status = "Pronta",
  statusCor = "dim",
  mostrouIntro = false,
}

local function normalizarArgs(args)
  if type(args) == "table" then
    return table.concat(args, " ")
  elseif type(args) == "string" then
    return args
  end
  return ""
end

local function limparLinha(texto)
  local limpo = texto:gsub("[\r\n\t]+", " ")
  limpo = limpo:gsub("%s+", " ")
  limpo = limpo:gsub("^%s+", ""):gsub("%s+$", "")
  return limpo
end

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

local function extrairPalavras(texto)
  local palavras = {}
  for p in texto:lower():gmatch("[a-z0-9]+") do
    if #p >= 2 then
      palavras[#palavras + 1] = p
    end
  end
  return palavras
end

local function contemBloqueada(palavras)
  for i = 1, #palavras do
    if BLOQUEADAS[palavras[i]] then return true end
  end
  return false
end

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
        if anterior then adicionarAresta(anterior, tok) end
        anterior = nil
        inicioFrase = true
      elseif BLOQUEADAS[tok] then
        anterior = nil
        inicioFrase = true
      else
        if inicioFrase then
          estado.inicios[#estado.inicios + 1] = tok
          inicioFrase = false
        end
        if anterior then adicionarAresta(anterior, tok) end
        anterior = tok
      end
    end

    if anterior then
      adicionarAresta(anterior, ".")
    end
  end
end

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

  local arquivos = nitro.listDir(DIR_TREINO)
  local lidos = 0
  if type(arquivos) == "table" then
    for i = 1, #arquivos do
      if lidos >= MAX_ARQUIVOS_TREINO then break end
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

local function aprenderFrase(texto, nitro)
  garantirCarregado(nitro)
  local limpa = limparLinha(texto)
  if #limpa == 0 then return false, "frase vazia" end

  local palavras = extrairPalavras(limpa)
  if contemBloqueada(palavras) then return false, "palavra bloqueada" end
  if #palavras < 3 then return false, "use pelo menos 3 palavras" end

  local vistas, distintas = {}, 0
  for i = 1, #palavras do
    local p = palavras[i]
    if not vistas[p] then
      vistas[p] = true
      distintas = distintas + 1
    end
  end
  if distintas <= 1 then return false, "apenas repeticao" end

  local novoTamanho = estado.memoriaBytes + #limpa + 1
  if novoTamanho > MAX_BYTES_MEMORIA then return false, "memoria cheia (60 KB)" end

  while #estado.memoria >= MAX_FRASES_MEMORIA do
    local removida = table.remove(estado.memoria, 1)
    estado.memoriaBytes = estado.memoriaBytes - #removida - 1
  end
  estado.memoria[#estado.memoria + 1] = limpa
  estado.memoriaBytes = estado.memoriaBytes + #limpa + 1

  indexarTexto(limpa)
  garantirPastas(nitro)
  nitro.writeFile(ARQ_MEMORIA, table.concat(estado.memoria, "\n"))
  return true, "Aprendido."
end

local function esquecerTudo(nitro)
  garantirPastas(nitro)
  nitro.writeFile(ARQ_MEMORIA, "")
  estado.memoria = {}
  estado.memoriaBytes = 0
  carregarTudo(nitro)
end

local function gerarResposta(mensagemUsuario)
  if estado.totalPalavras == 0 or #estado.inicios == 0 then
    estado.ultimaInicial = "-"
    return "Ainda nao aprendi textos. Digite frases ou coloque arquivos .txt em /Download/nina/treino/."
  end

  estado.interacoes = estado.interacoes + 1
  if SEMENTE_DEMO then
    math.randomseed(estado.interacoes)
  else
    math.randomseed(estado.interacoes * 31 + #(mensagemUsuario or "") * 7 + estado.totalPalavras)
  end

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

  local geradas = { atual }
  for _ = 1, MAX_PALAVRAS_RESPOSTA - 1 do
    local opcoes = estado.proximo[atual]
    if not opcoes or #opcoes == 0 then break end
    local prox = opcoes[math.random(#opcoes)]
    if prox == "." or prox == "!" or prox == "?" or BLOQUEADAS[prox] then break end
    geradas[#geradas + 1] = prox
    atual = prox
  end

  local frase = table.concat(geradas, " ")
  frase = frase:sub(1, 1):upper() .. frase:sub(2) .. "."
  return frase
end

local function quebrarLinhas(texto, largura)
  local linhas = {}
  if largura < 2 then largura = 2 end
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
  estado.historico[#estado.historico + 1] = { autor = autor, texto = texto }
  while #estado.historico > 60 do
    table.remove(estado.historico, 1)
  end
end

local function prepararIntroducao()
  if not estado.mostrouIntro then
    estado.mostrouIntro = true
    adicionarHistorico("info", "NINA aprende com textos em /Download/nina/ e com suas mensagens.")
    adicionarHistorico("info", "Cadeia de Markov: combina palavras sem entender significado.")
  end
end

local function enviarMensagem(nitro)
  local texto = limparLinha(estado.entrada)
  estado.entrada = ""
  if #texto == 0 then return end

  adicionarHistorico("voce", texto)

  local ok, motivo = aprenderFrase(texto, nitro)
  if ok then
    estado.status = "Frase aprendida"
    estado.statusCor = "ok"
  else
    estado.status = "Nao salvo: " .. motivo
    estado.statusCor = "warn"
  end

  local resposta = gerarResposta(texto)
  adicionarHistorico("nina", resposta)
end

local function addBtn(btns, nitro, x, y, w, label, fg, bg, action)
  nitro.rect(x, y, w, 1, bg)
  nitro.put(x + 1, y, label, fg, bg, math.max(1, w - 2))
  btns[#btns + 1] = { x = x, y = y, w = w, action = action }
end

return {
  title = "NINA",
  w = 78,
  h = 24,

  body = function(self, nitro)
    garantirCarregado(nitro)
    prepararIntroducao()

    local ox, oy = self.x + 1, self.y + 1
    local w = math.max(46, (self.w or 78) - 2)
    local h = math.max(16, (self.h or 24) - 2)
    self._btns = {}

    nitro.rect(ox, oy, w, h, PAL.bg)

    local hasSide = (w >= 64)
    local sideW = hasSide and 22 or 0
    local chatX = hasSide and (ox + sideW + 1) or ox
    local chatW = hasSide and (w - sideW - 1) or w

    -- Barra lateral estilo ChatGPT / Gemini
    if hasSide then
      nitro.rect(ox, oy, sideW, h, PAL.sidebar)
      nitro.put(ox + 1, oy, "*", PAL.sparkle, PAL.sidebar, 1)
      nitro.put(ox + 3, oy, "NINA AI", PAL.text, PAL.sidebar, sideW - 4)
      nitro.put(ox + 3, oy + 1, "Markov v2.0", PAL.dim, PAL.sidebar, sideW - 4)

      addBtn(self._btns, nitro, ox + 1, oy + 3, sideW - 2, "+ Nova conversa", PAL.text, PAL.inputBg, "new_chat")

      -- Card de estatisticas do grafo
      nitro.rect(ox + 1, oy + 5, sideW - 2, 5, PAL.card)
      nitro.put(ox + 2, oy + 5, "GRAFO MARKOV", PAL.accent, PAL.card, sideW - 4)
      nitro.put(ox + 2, oy + 6, "Frases:   " .. tostring(#estado.memoria), PAL.text, PAL.card, sideW - 4)
      nitro.put(ox + 2, oy + 7, "Palavras: " .. tostring(estado.totalPalavras), PAL.text, PAL.card, sideW - 4)
      nitro.put(ox + 2, oy + 8, "Inicio:   " .. tostring(estado.ultimaInicial), PAL.sparkle, PAL.card, sideW - 4)

      -- Acoes
      local actY = oy + h - 5
      addBtn(self._btns, nitro, ox + 1, actY,     sideW - 2, "Recarregar treino", PAL.accent, PAL.btnBg, "reload")
      addBtn(self._btns, nitro, ox + 1, actY + 2, sideW - 2, "Esquecer tudo",     PAL.err,    PAL.btnDanger, "forget")
      nitro.put(ox + 1, oy + h - 1, "Local • Sem internet", PAL.dim, PAL.sidebar, sideW - 2)
    end

    -- Cabecalho da area de chat
    nitro.rect(chatX, oy, chatW, 1, PAL.header)
    nitro.put(chatX + 1, oy, "*", PAL.sparkle, PAL.header, 1)
    nitro.put(chatX + 3, oy, "NINA", PAL.text, PAL.header, 8)
    nitro.put(chatX + 8, oy, "(Markov)", PAL.dim, PAL.header, 10)

    local stTxt = estado.status or "Pronta"
    local stCor = PAL[estado.statusCor] or PAL.dim
    if #stTxt > 0 and chatW > 22 then
      nitro.put(chatX + chatW - math.min(#stTxt, chatW - 20) - 1, oy, stTxt, stCor, PAL.header, chatW - 20)
    end

    -- Botoes compactos se tela estreita (< 64 cols)
    local chatTop = oy + 1
    if not hasSide then
      nitro.rect(chatX, chatTop, chatW, 1, PAL.sidebar)
      addBtn(self._btns, nitro, chatX + 1,  chatTop, 15, "Esquecer tudo",     PAL.err,    PAL.btnDanger, "forget")
      addBtn(self._btns, nitro, chatX + 17, chatTop, 19, "Recarregar treino", PAL.accent, PAL.btnBg,     "reload")
      chatTop = chatTop + 1
    end

    -- Area de mensagens com bolhas estilo ChatGPT/Gemini
    local chatBot = oy + h - 4
    local alturaChat = math.max(4, chatBot - chatTop + 1)
    local maxBubbleW = math.max(16, chatW - 6)

    local linhasVisiveis = {}
    for i = 1, #estado.historico do
      local item = estado.historico[i]
      if item.autor == "voce" then
        local q = quebrarLinhas(item.texto, maxBubbleW - 2)
        for j = 1, #q do
          linhasVisiveis[#linhasVisiveis + 1] = { tipo = "voce", texto = q[j], first = (j == 1) }
        end
        linhasVisiveis[#linhasVisiveis + 1] = { tipo = "gap" }
      elseif item.autor == "nina" then
        linhasVisiveis[#linhasVisiveis + 1] = { tipo = "nina_head" }
        local q = quebrarLinhas(item.texto, maxBubbleW - 2)
        for j = 1, #q do
          linhasVisiveis[#linhasVisiveis + 1] = { tipo = "nina", texto = q[j] }
        end
        linhasVisiveis[#linhasVisiveis + 1] = { tipo = "gap" }
      else
        local q = quebrarLinhas(item.texto, chatW - 4)
        for j = 1, #q do
          linhasVisiveis[#linhasVisiveis + 1] = { tipo = "info", texto = q[j] }
        end
      end
    end

    local comeco = math.max(1, #linhasVisiveis - alturaChat + 1)
    local y = chatTop
    for i = comeco, #linhasVisiveis do
      if y > chatBot then break end
      local ln = linhasVisiveis[i]
      if ln.tipo == "voce" then
        local bw = math.min(chatW - 4, math.max(10, #ln.texto + 2))
        local bx = chatX + chatW - bw - 1
        nitro.rect(bx, y, bw, 1, PAL.userBubble)
        nitro.put(bx + 1, y, ln.texto, PAL.text, PAL.userBubble, bw - 2)
      elseif ln.tipo == "nina_head" then
        nitro.put(chatX + 1, y, "*", PAL.sparkle, PAL.bg, 1)
        nitro.put(chatX + 3, y, "NINA", PAL.accent, PAL.bg, 10)
      elseif ln.tipo == "nina" then
        local bw = math.min(chatW - 4, #ln.texto + 2)
        nitro.rect(chatX + 1, y, bw, 1, PAL.card)
        nitro.put(chatX + 2, y, ln.texto, PAL.text, PAL.card, bw - 2)
      elseif ln.tipo == "info" then
        nitro.put(chatX + 2, y, ln.texto, PAL.dim, PAL.bg, chatW - 4)
      end
      y = y + 1
    end

    -- Barra de entrada (estilo Gemini/ChatGPT)
    local yInput = oy + h - 3
    local sendW = 8
    local inW = chatW - sendW - 3
    nitro.rect(chatX + 1, yInput, inW, 2, PAL.inputBg)
    addBtn(self._btns, nitro, chatX + 2 + inW, yInput, sendW, "Enviar", PAL.bg, PAL.accent, "send")

    if #estado.entrada == 0 then
      nitro.put(chatX + 2, yInput, "Converse ou ensine algo para a NINA...", PAL.dim, PAL.inputBg, inW - 2)
    else
      local vis = estado.entrada
      local maxV = inW - 3
      if #vis > maxV then vis = vis:sub(#vis - maxV + 1) end
      nitro.put(chatX + 2, yInput, vis .. "_", PAL.text, PAL.inputBg, inW - 2)
    end
    nitro.put(chatX + 2, yInput + 1, "Enter: enviar | Esc: sair", PAL.dim, PAL.inputBg, inW - 2)

    -- Rodape
    nitro.put(chatX + 1, oy + h - 1,
      "Grafo: " .. tostring(estado.totalPalavras) .. " palavras | Inicio: " .. tostring(estado.ultimaInicial),
      PAL.dim, PAL.bg, chatW - 2)
  end,

  onKey = function(self, char, code, nitro)
    garantirCarregado(nitro)

    if code == 1 or char == 27 then
      return false
    end

    if code == 28 or char == 13 or char == 10 then
      enviarMensagem(nitro)
      return true
    end

    if code == 63 then
      local lidos = carregarTudo(nitro)
      estado.status = "Treino: " .. tostring(lidos) .. " arq."
      estado.statusCor = "ok"
      return true
    end

    if code == 14 or char == 8 then
      if #estado.entrada > 0 then
        estado.entrada = estado.entrada:sub(1, #estado.entrada - 1)
      end
      return true
    end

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
    if self._btns then
      for _, b in ipairs(self._btns) do
        if y == b.y and x >= b.x and x < b.x + b.w then
          if b.action == "send" then
            enviarMensagem(nitro)
          elseif b.action == "new_chat" then
            estado.historico = {}
            estado.mostrouIntro = false
            prepararIntroducao()
            estado.status = "Nova conversa"
            estado.statusCor = "dim"
          elseif b.action == "forget" then
            esquecerTudo(nitro)
            estado.ultimaInicial = "-"
            estado.status = "Memoria apagada"
            estado.statusCor = "warn"
            adicionarHistorico("info", "Memoria apagada. Grafo reconstruido apenas com o treino.")
          elseif b.action == "reload" then
            local lidos = carregarTudo(nitro)
            estado.status = "Treino: " .. tostring(lidos) .. " arq."
            estado.statusCor = "ok"
            adicionarHistorico("info", "Treino recarregado (" .. tostring(lidos) .. " arq., " .. tostring(estado.totalPalavras) .. " palavras).")
          end
          return true
        end
      end
    end
    return true
  end,

  commands = {
    fala = function(args, nitro)
      garantirCarregado(nitro)
      return gerarResposta(normalizarArgs(args))
    end,

    ensina = function(args, nitro)
      garantirCarregado(nitro)
      local ok, msg = aprenderFrase(normalizarArgs(args), nitro)
      if ok then return "Aprendido." end
      return "Nao aprendido: " .. msg .. "."
    end,

    recarrega = function(args, nitro)
      local lidos = carregarTudo(nitro)
      return "Treino recarregado: " .. tostring(lidos) .. " arquivo(s), " .. tostring(estado.totalPalavras) .. " palavras."
    end,

    esquece = function(args, nitro)
      esquecerTudo(nitro)
      return "Memoria apagada. Grafo com " .. tostring(estado.totalPalavras) .. " palavras (so o treino)."
    end,

    status = function(args, nitro)
      garantirCarregado(nitro)
      return "Palavras no grafo: " .. tostring(estado.totalPalavras) .. " | Frases na memoria: " .. tostring(#estado.memoria) .. " | Memoria: " .. tostring(estado.memoriaBytes) .. " bytes"
    end,
  },
}
