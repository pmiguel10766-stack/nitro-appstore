-- name: Nitro IA
-- desc: Assistente de IA estilo chat (usa a IA local do Nitro OS)
-- ver: 3.1
-- LIMITES:
-- - Usa nitro.ia(prompt). Prompt ate 1000 caracteres.
-- - Resposta ate 8 KB. Espera maxima 15 s. Um pedido por vez.
-- - Historico preservado na sessao; /salvar tenta gravar em disco se permitido.

local MAX_PROMPT = 1000
local MAX_HIST = 40
local MAX_CONVS = 15
local ARQ_SAVE = "nitro_ia_historico.txt"

local sessaoLocal = nil

-- Cria uma nova estrutura de conversa
local function criarConversa(nome)
  return {
    nome = nome or "Nova conversa",
    autoNome = (nome == nil),
    historico = {}
  }
end

-- Retorna ou cria o armazenamento em memoria da sessao (seguro sem _G)
local function getSessao()
  local store = sessaoLocal
  if type(_G) == "table" then
    store = _G._nitro_ia_sessao
  end
  if type(store) ~= "table" or type(store.conversas) ~= "table" then
    store = {
      conversas = { criarConversa() },
      ativaIdx = 1,
      mostrarBarra = true
    }
    if type(_G) == "table" then
      _G._nitro_ia_sessao = store
    end
  end
  sessaoLocal = store
  if #store.conversas == 0 then
    table.insert(store.conversas, criarConversa())
    store.ativaIdx = 1
  end
  return store
end

-- Retorna a conversa atualmente selecionada
local function getConversaAtiva(self)
  local s = self.sessao or getSessao()
  if s.ativaIdx < 1 or s.ativaIdx > #s.conversas then
    s.ativaIdx = 1
  end
  return s.conversas[s.ativaIdx]
end

-- Inicializa o estado da janela em self na primeira execucao
local function initEstado(self, nitro)
  local sessao = getSessao()
  self.sessao = sessao
  if self.entrada == nil then
    self.entrada = ""
    self.ocupado = false
    self.msg = "Pronto."
    self.msgCor = nitro.colors.dim
    self.rolagem = 0
  end
end

-- Gera um nome curto para a conversa a partir da primeira pergunta
local function gerarNome(texto)
  local limpo = string.gsub(tostring(texto or ""), "[%c]+", " ")
  limpo = string.match(limpo, "^%s*(.-)%s*$") or ""
  if limpo == "" then
    return "Nova conversa"
  end
  if #limpo > 16 then
    return string.sub(limpo, 1, 14) .. ".."
  end
  return limpo
end

-- Adiciona uma mensagem ao historico da conversa ativa
local function addHistorico(self, autor, texto)
  local conv = getConversaAtiva(self)
  table.insert(conv.historico, {
    autor = autor,
    texto = tostring(texto or "")
  })
  while #conv.historico > MAX_HIST do
    table.remove(conv.historico, 1)
  end
end

-- Cria e seleciona uma nova conversa no topo da lista
local function novaConversa(self, nitro)
  local s = self.sessao
  local atual = getConversaAtiva(self)
  if #atual.historico == 0 then
    self.rolagem = 0
    self.msg = "Ja esta em uma nova conversa."
    self.msgCor = nitro.colors.dim
    return
  end
  table.insert(s.conversas, 1, criarConversa())
  while #s.conversas > MAX_CONVS do
    table.remove(s.conversas)
  end
  s.ativaIdx = 1
  self.rolagem = 0
  self.msg = "Nova conversa criada."
  self.msgCor = nitro.colors.ok
end

-- Divide o texto em linhas de no maximo largura caracteres nos espacos
local function quebrar(texto, largura)
  if not largura or largura < 10 then
    largura = 10
  end
  local s = tostring(texto or "")
  s = string.gsub(s, "\r\n", "\n")
  s = string.gsub(s, "\r", "\n")
  local linhas = {}
  local pos = 1
  local len = #s

  while pos <= len + 1 do
    local nl = string.find(s, "\n", pos, true)
    local trecho
    if nl then
      trecho = string.sub(s, pos, nl - 1)
      pos = nl + 1
    else
      trecho = string.sub(s, pos)
      pos = len + 2
    end

    if #trecho == 0 then
      table.insert(linhas, "")
    else
      while #trecho > largura do
        local corte = nil
        for i = largura, 1, -1 do
          if string.sub(trecho, i, i) == " " then
            corte = i
            break
          end
        end
        if corte and corte > 1 then
          table.insert(linhas, string.sub(trecho, 1, corte - 1))
          trecho = string.sub(trecho, corte + 1)
        else
          table.insert(linhas, string.sub(trecho, 1, largura))
          trecho = string.sub(trecho, largura + 1)
        end
      end
      if #trecho > 0 then
        table.insert(linhas, trecho)
      end
    end
  end

  if #linhas == 0 then
    table.insert(linhas, "")
  end
  return linhas
end

-- Monta o prompt com contexto recente da conversa respeitando 1000 caracteres
local function montarPrompt(self, novaPergunta)
  local conv = getConversaAtiva(self)
  local atual = "Usuario: " .. novaPergunta .. "\nAssistente:"
  if #atual >= MAX_PROMPT then
    return string.sub(novaPergunta, 1, MAX_PROMPT)
  end

  local partes = {}
  local usado = #atual

  for i = #conv.historico, 1, -1 do
    local item = conv.historico[i]
    if item.autor == "voce" or item.autor == "ia" then
      local tag = (item.autor == "voce") and "Usuario: " or "Assistente: "
      local bloco = tag .. item.texto .. "\n"
      if usado + #bloco <= MAX_PROMPT then
        table.insert(partes, 1, bloco)
        usado = usado + #bloco
      else
        break
      end
    end
  end

  table.insert(partes, atual)
  return table.concat(partes)
end

-- Salva todas as conversas em arquivo caso o sistema permita acesso a disco
local function salvarDisco(self)
  local ok, err = pcall(function()
    if not io or not io.open then
      error("sem suporte a disco")
    end
    local f, ferr = io.open(ARQ_SAVE, "w")
    if not f then
      error(ferr or "nao foi possivel abrir arquivo")
    end
    for _, conv in ipairs(self.sessao.conversas) do
      local nomeLimpo = string.gsub(conv.nome or "Conversa", "[\r\n|]+", " ")
      f:write("CONV|" .. nomeLimpo .. "\n")
      for _, item in ipairs(conv.historico) do
        local textoLimpo = string.gsub(item.texto, "[\r\n]+", " ")
        f:write(item.autor .. "|" .. textoLimpo .. "\n")
      end
    end
    f:close()
  end)
  return ok, err
end

-- Carrega as conversas do arquivo caso exista e o sistema permita
local function carregarDisco(self)
  local ok, err = pcall(function()
    if not io or not io.open then
      error("sem suporte a disco")
    end
    local f, ferr = io.open(ARQ_SAVE, "r")
    if not f then
      error(ferr or "arquivo nao encontrado")
    end
    local novas = {}
    local atual = nil
    for linha in f:lines() do
      local tipo, resto = string.match(linha, "^([^|]+)|(.*)$")
      if tipo == "CONV" then
        atual = criarConversa(resto)
        atual.autoNome = false
        table.insert(novas, atual)
      elseif tipo and resto then
        if not atual then
          atual = criarConversa("Importada")
          atual.autoNome = false
          table.insert(novas, atual)
        end
        table.insert(atual.historico, { autor = tipo, texto = resto })
      end
    end
    f:close()
    if #novas == 0 then
      error("historico vazio")
    end
    self.sessao.conversas = novas
    self.sessao.ativaIdx = 1
  end)
  return ok, err
end

-- Trunca texto para caber na largura informada
local function truncar(texto, maxLen)
  if #texto <= maxLen then
    return texto
  end
  if maxLen <= 2 then
    return string.sub(texto, 1, maxLen)
  end
  return string.sub(texto, 1, maxLen - 2) .. ".."
end

-- Desenha a interface estilo Gemini/ChatGPT com barra lateral de historico
local function desenhar(self, nitro)
  local ox, oy = self.x or 0, self.y or 0
  local w, h = self.w or 74, self.h or 22
  local c = nitro.colors
  local s = self.sessao
  local conv = getConversaAtiva(self)

  local barraW = (s.mostrarBarra and w >= 50) and 20 or 0
  local chatX = ox + 1 + barraW
  local chatW = w - barraW

  -- Fundo principal
  nitro.rect(ox + 1, oy + 1, w, h, c.bg)

  -- Linha 1: cabecalho moderno
  nitro.rect(ox + 1, oy + 1, w, 1, c.panel)
  local btnBarra = s.mostrarBarra and "[<]" or "[>]"
  nitro.put(ox + 2, oy + 1, btnBarra, c.dim, c.panel, 3)
  nitro.put(ox + 6, oy + 1, "* NITRO IA", c.accent, c.panel, 10)

  local badge = "ONLINE"
  local badgeCor = c.ok
  if self.ocupado then
    badge = "PENSANDO..."
    badgeCor = c.warn
  elseif self.rolagem > 0 then
    badge = "ROLAGEM +" .. tostring(self.rolagem)
    badgeCor = c.dim
  end
  nitro.put(ox + w - #badge, oy + 1, badge, badgeCor, c.panel, #badge)

  -- Nome da conversa ativa no cabecalho
  local espacoTitulo = w - 18 - #badge - 2
  if espacoTitulo >= 8 then
    local tituloCab = "| " .. truncar(conv.nome, espacoTitulo - 2)
    nitro.put(ox + 17, oy + 1, tituloCab, c.text, c.panel, espacoTitulo)
  end

  -- Barra lateral (Historico de conversas)
  if barraW > 0 then
    local altBarra = h - 3
    nitro.rect(ox + 1, oy + 2, barraW - 1, altBarra, c.panel)

    -- Botao + Nova conversa (linha 2)
    nitro.rect(ox + 2, oy + 2, barraW - 3, 1, c.barbg)
    nitro.put(ox + 2, oy + 2, " + Nova conversa", c.accent, c.barbg, barraW - 3)

    -- Subtitulo (linha 3)
    nitro.put(ox + 2, oy + 3, "CONVERSAS", c.dim, c.panel, barraW - 3)

    -- Lista de conversas (linhas 4 ate h-3)
    local maxItens = (h - 3) - 4 + 1
    for i = 1, math.min(#s.conversas, maxItens) do
      local item = s.conversas[i]
      local py = oy + 3 + i
      local ativa = (i == s.ativaIdx)
      local bgItem = ativa and c.barbg or c.panel
      local fgItem = ativa and c.text or c.dim
      local prefixo = ativa and "> " or "  "
      if ativa then
        nitro.rect(ox + 1, py, barraW - 1, 1, bgItem)
      end
      local rotulo = truncar(prefixo .. item.nome, barraW - 3)
      nitro.put(ox + 2, py, rotulo, fgItem, bgItem, barraW - 3)
    end

    -- Divisor vertical
    for y = 2, h - 2 do
      nitro.put(ox + barraW, oy + y, "|", c.dim, c.bg, 1)
    end
  end

  -- Area do chat (linhas 3 ate h-3)
  local largHist = chatW - 3
  local altHist = (h - 3) - 3 + 1

  if #conv.historico == 0 then
    -- Tela inicial estilo Gemini/ChatGPT quando a conversa esta vazia
    local cy = oy + 3 + math.max(1, math.floor(altHist / 2) - 2)
    nitro.put(chatX + 2, cy, "* Ola! Como posso ajudar hoje?", c.accent, c.bg, largHist)
    nitro.put(chatX + 2, cy + 2, "Digite uma pergunta abaixo e pressione Enter.", c.text, c.bg, largHist)
    nitro.put(chatX + 2, cy + 3, "Comandos: /renomear <nome> | /apagar | /ajuda", c.dim, c.bg, largHist)
  else
    local linhasRender = {}

    for idx, item in ipairs(conv.historico) do
      if item.autor == "voce" then
        local quebradas = quebrar(item.texto, largHist - 4)
        for i, linha in ipairs(quebradas) do
          local prefixo = (i == 1) and "> " or "  "
          table.insert(linhasRender, {
            texto = " " .. prefixo .. linha,
            cor = c.text,
            bg = c.barbg
          })
        end
        table.insert(linhasRender, { texto = "", cor = c.bg, bg = c.bg })

      elseif item.autor == "ia" then
        table.insert(linhasRender, {
          texto = "* Nitro IA",
          cor = c.accent,
          bg = c.bg
        })
        local quebradas = quebrar(item.texto, largHist - 2)
        for _, linha in ipairs(quebradas) do
          table.insert(linhasRender, {
            texto = "  " .. linha,
            cor = c.text,
            bg = c.bg
          })
        end
        table.insert(linhasRender, { texto = "", cor = c.bg, bg = c.bg })

      else
        local quebradas = quebrar("[i] " .. item.texto, largHist)
        for _, linha in ipairs(quebradas) do
          table.insert(linhasRender, {
            texto = linha,
            cor = c.dim,
            bg = c.bg
          })
        end
        if idx < #conv.historico then
          table.insert(linhasRender, { texto = "", cor = c.bg, bg = c.bg })
        end
      end
    end

    if #linhasRender > 0 and linhasRender[#linhasRender].texto == "" then
      table.remove(linhasRender)
    end

    local total = #linhasRender
    local maxRolagem = math.max(0, total - altHist)
    if self.rolagem > maxRolagem then
      self.rolagem = maxRolagem
    elseif self.rolagem < 0 then
      self.rolagem = 0
    end

    local fim = total - self.rolagem
    local inicio = math.max(1, fim - altHist + 1)
    for i = inicio, fim do
      local linha = linhasRender[i]
      local py = oy + 3 + (i - inicio)
      if linha.bg ~= c.bg then
        nitro.rect(chatX + 1, py, chatW - 2, 1, linha.bg)
      end
      nitro.put(chatX + 1, py, linha.texto, linha.cor, linha.bg, largHist)
    end
  end

  -- Linha h-2: caixa de entrada com contador de caracteres
  nitro.rect(chatX + 1, oy + h - 2, chatW - 1, 1, c.barbg)
  local contador = tostring(#self.entrada) .. "/" .. tostring(MAX_PROMPT)
  local maxVis = math.max(8, chatW - #contador - 6)
  local visEntrada = self.entrada
  if #visEntrada > maxVis then
    visEntrada = string.sub(visEntrada, #visEntrada - maxVis + 1)
  end
  nitro.put(chatX + 2, oy + h - 2, "> " .. visEntrada .. "_", c.text, c.barbg, maxVis + 3)

  local contCor = (#self.entrada > 900) and c.warn or c.dim
  nitro.put(ox + w - #contador, oy + h - 2, contador, contCor, c.barbg, #contador)

  -- Linha h-1: barra de status
  nitro.put(ox + 2, oy + h - 1, self.msg or "", self.msgCor or c.dim, c.bg, w - 2)

  -- Linha h: atalhos
  nitro.put(ox + 2, oy + h, "Enter envia | Tab barra | Setas rolam | /ajuda | Esc sai", c.dim, c.bg, w - 2)
end

-- Trata comandos locais digitados no chat
local function tratarComando(self, texto, nitro)
  local cmd, arg = string.match(texto, "^(%S+)%s*(.*)$")
  cmd = string.lower(cmd or "")

  if cmd == "/novo" or cmd == "/nova" then
    novaConversa(self, nitro)
    return true

  elseif cmd == "/limpar" then
    local conv = getConversaAtiva(self)
    conv.historico = {}
    conv.nome = "Nova conversa"
    conv.autoNome = true
    self.rolagem = 0
    self.msg = "Conversa limpa."
    self.msgCor = nitro.colors.ok
    return true

  elseif cmd == "/renomear" or cmd == "/titulo" then
    local novoNome = string.match(arg or "", "^%s*(.-)%s*$") or ""
    if novoNome == "" then
      self.msg = "Use: /renomear <nome>"
      self.msgCor = nitro.colors.warn
    else
      local conv = getConversaAtiva(self)
      conv.nome = novoNome
      conv.autoNome = false
      self.msg = "Conversa renomeada."
      self.msgCor = nitro.colors.ok
    end
    return true

  elseif cmd == "/apagar" then
    local s = self.sessao
    if #s.conversas > 1 then
      table.remove(s.conversas, s.ativaIdx)
      if s.ativaIdx > #s.conversas then
        s.ativaIdx = #s.conversas
      end
      self.msg = "Conversa apagada."
    else
      s.conversas[1] = criarConversa()
      self.msg = "Conversa reiniciada."
    end
    self.rolagem = 0
    self.msgCor = nitro.colors.ok
    return true

  elseif cmd == "/barra" then
    self.sessao.mostrarBarra = not self.sessao.mostrarBarra
    self.msg = self.sessao.mostrarBarra and "Barra exibida." or "Barra oculta."
    self.msgCor = nitro.colors.dim
    return true

  elseif cmd == "/salvar" then
    local ok, err = salvarDisco(self)
    if ok then
      self.msg = "Salvo em " .. ARQ_SAVE
      self.msgCor = nitro.colors.ok
    else
      self.msg = "Disco indisponivel; salvo na sessao."
      self.msgCor = nitro.colors.warn
      addHistorico(self, "info", "Aviso ao salvar em disco: " .. tostring(err))
    end
    return true

  elseif cmd == "/carregar" then
    local ok, err = carregarDisco(self)
    if ok then
      self.rolagem = 0
      self.msg = "Historico carregado."
      self.msgCor = nitro.colors.ok
    else
      self.msg = "Nao foi possivel carregar."
      self.msgCor = nitro.colors.err
      addHistorico(self, "info", "Erro ao carregar: " .. tostring(err))
    end
    return true

  elseif cmd == "/ajuda" then
    addHistorico(self, "info", "Comandos: /novo, /renomear <nome>, /apagar, /limpar, /barra, /salvar, /carregar.")
    self.rolagem = 0
    self.msg = "Ajuda exibida."
    self.msgCor = nitro.colors.dim
    return true
  end

  return false
end

-- Envia o prompt com contexto da conversa para nitro.ia
local function enviarPergunta(self, nitro)
  if self.ocupado then
    self.msg = "Aguarde a resposta anterior."
    self.msgCor = nitro.colors.warn
    return
  end

  local texto = string.match(self.entrada, "^%s*(.-)%s*$") or ""
  if texto == "" then
    return
  end

  if string.sub(texto, 1, 1) == "/" then
    if tratarComando(self, texto, nitro) then
      self.entrada = ""
      return
    end
  end

  local conv = getConversaAtiva(self)
  if conv.autoNome then
    conv.nome = gerarNome(texto)
    conv.autoNome = false
  end

  local prompt = montarPrompt(self, texto)
  addHistorico(self, "voce", texto)
  self.entrada = ""
  self.rolagem = 0
  self.ocupado = true
  self.msg = "Pensando..."
  self.msgCor = nitro.colors.dim
  desenhar(self, nitro)

  local resposta, erro = nitro.ia(prompt)
  if resposta then
    addHistorico(self, "ia", resposta)
    self.msg = "Pronto."
    self.msgCor = nitro.colors.ok
  else
    local msgErro = tostring(erro or "falha desconhecida")
    addHistorico(self, "info", "Erro: " .. msgErro)
    self.msg = msgErro
    self.msgCor = nitro.colors.err
  end

  self.rolagem = 0
  self.ocupado = false
end

return {
  title = "Nitro IA",
  w = 74,
  h = 22,

  body = function(self, nitro)
    initEstado(self, nitro)
    desenhar(self, nitro)
  end,

  onKey = function(self, char, code, nitro)
    initEstado(self, nitro)

    if code == 1 then
      return false
    elseif code == 15 then
      self.sessao.mostrarBarra = not self.sessao.mostrarBarra
      return true
    elseif code == 200 then
      self.rolagem = (self.rolagem or 0) + 1
      return true
    elseif code == 208 then
      self.rolagem = math.max(0, (self.rolagem or 0) - 1)
      return true
    elseif code == 201 then
      self.rolagem = (self.rolagem or 0) + 5
      return true
    elseif code == 209 then
      self.rolagem = math.max(0, (self.rolagem or 0) - 5)
      return true
    elseif code == 28 or char == 13 then
      enviarPergunta(self, nitro)
      return true
    elseif code == 14 or char == 8 then
      if not self.ocupado and #self.entrada > 0 then
        self.entrada = string.sub(self.entrada, 1, #self.entrada - 1)
      end
      return true
    elseif type(char) == "number" and char >= 32 and char <= 126 then
      if not self.ocupado and #self.entrada < MAX_PROMPT then
        self.entrada = self.entrada .. string.char(char)
      end
      return true
    end

    return true
  end,

  onTouch = function(self, x, y, nitro)
    initEstado(self, nitro)
    if self.ocupado then
      return true
    end

    local ox, oy = self.x or 0, self.y or 0
    local w, h = self.w or 74, self.h or 22
    local rx, ry = x - ox, y - oy
    if rx < 1 or ry < 1 then
      rx, ry = x, y
    end

    -- Clique no botao [<] / [>] no cabecalho
    if ry == 1 and rx >= 2 and rx <= 5 then
      self.sessao.mostrarBarra = not self.sessao.mostrarBarra
      return true
    end

    -- Cliques na barra lateral
    local barraW = (self.sessao.mostrarBarra and w >= 50) and 20 or 0
    if barraW > 0 and rx >= 1 and rx < barraW then
      if ry == 2 then
        novaConversa(self, nitro)
        return true
      elseif ry >= 4 and ry <= h - 3 then
        local idx = ry - 3
        if idx >= 1 and idx <= #self.sessao.conversas then
          self.sessao.ativaIdx = idx
          self.rolagem = 0
          self.msg = "Conversa: " .. self.sessao.conversas[idx].nome
          self.msgCor = nitro.colors.dim
        end
        return true
      end
    end

    return true
  end,

  commands = {
    pergunta = function(args, nitro)
      local texto = ""
      if type(args) == "table" then
        texto = table.concat(args, " ")
      elseif type(args) == "string" then
        texto = args
      end
      texto = string.match(texto, "^%s*(.-)%s*$") or ""
      if texto == "" then
        return "prompt vazio"
      end
      if #texto > MAX_PROMPT then
        return "prompt grande demais (max 1000)"
      end
      local resposta, erro = nitro.ia(texto)
      if resposta then
        return resposta
      end
      return tostring(erro or "falha desconhecida")
    end,
  },
}
