-- name: Nitro IA
-- desc: Assistente de IA com Modo Chat e Modo Cowork (API nitro.fs)
-- ver: 5.4
-- LIMITES:
-- - Usa nitro.ia(prompt). Prompt ate 1000 caracteres.
-- - Resposta ate 8 KB. Espera maxima 15 s. Um pedido por vez.
-- - Cowork usa nitro.listDir, readFile e writeFile dentro de /Download/.
-- - Historico preservado na sessao; /salvar tenta gravar em disco se permitido.

local MAX_PROMPT = 1000
local MAX_HIST = 40
local MAX_CONVS = 15
local MAX_PASSOS_COWORK = 4
local APP_CFG = "nitro_ia"
local LIMITE_CFG = 15000

local SUGESTOES_CHAT = {
  "Explique como funciona o OpenComputers",
  "Me de ideias de projetos em Lua",
  "Resuma a historia do Piaui",
}

local SUGESTOES_COWORK = {
  "Liste e organize os arquivos da pasta",
  "Crie um relatorio resumo em relatorio.txt",
  "Gere uma planilha tarefas.csv de exemplo",
}

local sessaoLocal = nil

local function criarConversa(nome, modo)
  return {
    nome = nome or "Nova conversa",
    autoNome = (nome == nil),
    modo = (modo == "cowork") and "cowork" or "chat",
    pastaAtual = "",
    historico = {}
  }
end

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

local function getConversaAtiva(self)
  local s = self.sessao or getSessao()
  if s.ativaIdx < 1 or s.ativaIdx > #s.conversas then
    s.ativaIdx = 1
  end
  local conv = s.conversas[s.ativaIdx]
  if not conv.modo then
    conv.modo = "chat"
  end
  if not conv.pastaAtual then
    conv.pastaAtual = ""
  end
  return conv
end

local function getCores(nitro)
  if type(nitro) == "table" and type(nitro.colors) == "table" then
    return nitro.colors
  end
  return {}
end

local function initEstado(self, nitro)
  if nitro then
    self._nitro = nitro
  else
    nitro = self._nitro
  end
  local sessao = getSessao()
  self.sessao = sessao
  if self.entrada == nil then
    local c = getCores(nitro)
    self.entrada = ""
    self.ocupado = false
    self.statusFS = false
    self.msg = "Pronto."
    self.msgCor = c.dim
    self.rolagem = 0
  end
end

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

local function colarTexto(self, texto, nitro)
  if self.ocupado then
    return
  end
  nitro = nitro or self._nitro
  local c = getCores(nitro)
  local s = tostring(texto or "")
  s = string.gsub(s, "[\r\n]+", " ")
  s = string.gsub(s, "[^%g ]", "")
  if s == "" then
    return
  end
  local livre = MAX_PROMPT - #self.entrada
  if livre > 0 then
    self.entrada = self.entrada .. string.sub(s, 1, livre)
    self.msg = "Colado (" .. tostring(math.min(#s, livre)) .. " B)."
    self.msgCor = c.ok
  else
    self.msg = "Limite de " .. tostring(MAX_PROMPT) .. " caracteres atingido."
    self.msgCor = c.warn
  end
end

local function enviarParaClipboard(self, nitro, texto)
  local s = tostring(texto or "")
  if s == "" then
    return false, "nada para copiar"
  end

  local copiouSistema = false
  if type(nitro) == "table" then
    if type(nitro.copy) == "function" then
      copiouSistema = pcall(nitro.copy, s)
    elseif type(nitro.setClipboard) == "function" then
      copiouSistema = pcall(nitro.setClipboard, s)
    elseif type(nitro.clipboard) == "table" and type(nitro.clipboard.set) == "function" then
      copiouSistema = pcall(nitro.clipboard.set, s)
    end
  end

  if type(_G) == "table" then
    _G._nitro_clipboard = s
  end
  if self.sessao then
    self.sessao.ultimoCopiado = s
  end

  return true, copiouSistema
end

local function copiarUltimaResposta(self, nitro, tudo)
  nitro = nitro or self._nitro
  local c = getCores(nitro)
  local conv = getConversaAtiva(self)
  local texto = ""

  if tudo then
    local partes = {}
    for _, item in ipairs(conv.historico) do
      local tag = (item.autor == "voce") and "Voce: "
        or (item.autor == "ia") and "Nitro IA: "
        or (item.autor == "fs") and "[FS] "
        or "[i] "
      table.insert(partes, tag .. tostring(item.texto or ""))
    end
    texto = table.concat(partes, "\n\n")
  else
    for i = #conv.historico, 1, -1 do
      if conv.historico[i].autor == "ia" then
        texto = conv.historico[i].texto
        break
      end
    end
    if texto == "" and #conv.historico > 0 then
      texto = conv.historico[#conv.historico].texto
    end
    if texto == "" then
      texto = self.entrada or ""
    end
  end

  local ok, info = enviarParaClipboard(self, nitro, texto)
  if ok then
    if info then
      self.msg = "Copiado (" .. tostring(#texto) .. " B)."
    else
      self.msg = "Copiado na sessao (" .. tostring(#texto) .. " B)."
    end
    self.msgCor = c.ok
  else
    self.msg = "Nada para copiar."
    self.msgCor = c.warn
  end
end

local function novaConversa(self, nitro)
  nitro = nitro or self._nitro
  local c = getCores(nitro)
  local s = self.sessao
  local atual = getConversaAtiva(self)
  if #atual.historico == 0 then
    self.rolagem = 0
    self.msg = "Ja esta em uma nova conversa."
    self.msgCor = c.dim
    return
  end
  table.insert(s.conversas, 1, criarConversa(nil, atual.modo))
  while #s.conversas > MAX_CONVS do
    table.remove(s.conversas)
  end
  s.ativaIdx = 1
  self.rolagem = 0
  self.msg = "Nova conversa criada (" .. atual.modo .. ")."
  self.msgCor = c.ok
end

local function apagarAtiva(self, nitro)
  nitro = nitro or self._nitro
  local c = getCores(nitro)
  local s = self.sessao
  if #s.conversas > 1 then
    table.remove(s.conversas, s.ativaIdx)
    if s.ativaIdx > #s.conversas then
      s.ativaIdx = #s.conversas
    end
    self.msg = "Conversa apagada."
  else
    local modoAtual = s.conversas[1].modo
    s.conversas[1] = criarConversa(nil, modoAtual)
    self.msg = "Conversa reiniciada."
  end
  self.rolagem = 0
  self.msgCor = c.ok
end

local function alternarModo(self, nitro, destino)
  nitro = nitro or self._nitro
  local c = getCores(nitro)
  local conv = getConversaAtiva(self)
  if destino == "chat" or destino == "cowork" then
    conv.modo = destino
  else
    conv.modo = (conv.modo == "cowork") and "chat" or "cowork"
  end
  self.rolagem = 0
  if conv.modo == "cowork" then
    self.msg = "Modo Cowork ativo (acesso via nitro.fs)."
    self.msgCor = c.accent
  else
    self.msg = "Modo Chat ativo."
    self.msgCor = c.ok
  end
end

-- Normaliza caminho relativo a pastaAtual do Cowork
local function resolverCaminho(conv, caminho)
  local p = string.match(tostring(caminho or ""), "^%s*(.-)%s*$") or ""
  p = string.gsub(p, "\\", "/")
  if p == "" or p == "." then
    return conv.pastaAtual or ""
  end
  if string.sub(p, 1, 1) == "/" then
    return p
  end
  if conv.pastaAtual and conv.pastaAtual ~= "" then
    local base = string.gsub(conv.pastaAtual, "/+$", "")
    return base .. "/" .. p
  end
  return p
end

-- Adaptador de arquivos: usa a API real do Nitro OS (listDir, readFile, writeFile).
-- So /Download/ pode ser gravado; caminhos relativos ficam dentro de /Download/.
local BASE_FS = "/Download/"

local function caminhoReal(p)
  p = tostring(p or "")
  if string.sub(p, 1, 1) == "/" then
    return p
  end
  return BASE_FS .. p
end

local function fsDisponivel(nitro)
  return type(nitro) == "table" and type(nitro.readFile) == "function"
end

local function fsListar(nitro, conv, pasta)
  if type(nitro) ~= "table" or type(nitro.listDir) ~= "function" then
    return nil, "API nitro.listDir indisponivel"
  end
  local alvo = caminhoReal(resolverCaminho(conv, pasta))
  local ok, res = pcall(nitro.listDir, alvo)
  if not ok then
    return nil, tostring(res)
  end
  if type(res) ~= "table" then
    return nil, "pasta invalida ou sem acesso (so /apps e /Download)"
  end
  return res
end

local function fsLer(nitro, conv, caminho)
  if type(nitro) ~= "table" or type(nitro.readFile) ~= "function" then
    return nil, "API nitro.readFile indisponivel"
  end
  local ok, res = pcall(nitro.readFile, caminhoReal(resolverCaminho(conv, caminho)))
  if not ok then
    return nil, tostring(res)
  end
  if type(res) ~= "string" then
    return nil, "nao foi possivel ler (nao existe ou fora de /apps e /Download)"
  end
  return res
end

local function fsEscrever(nitro, conv, caminho, conteudo)
  if type(nitro) ~= "table" or type(nitro.writeFile) ~= "function" then
    return false, "API nitro.writeFile indisponivel"
  end
  local alvo = caminhoReal(resolverCaminho(conv, caminho))
  local ok, res = pcall(nitro.writeFile, alvo, tostring(conteudo or ""))
  if not ok then
    return false, tostring(res)
  end
  if res ~= true then
    return false, "falha ao gravar (so /Download/, maximo 64 KB)"
  end
  return true, alvo
end

local function fsMover(nitro, conv, origem, destino)
  return false, "mover nao existe na API atual (use /exportar para criar um arquivo novo)"
end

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

local function montarPrompt(self, novaPergunta, contextoExtra)
  local conv = getConversaAtiva(self)
  local cabecalho = ""

  if conv.modo == "cowork" then
    cabecalho =
      "[MODO COWORK] Para arquivos use comandos exatos (1/linha):\n" ..
      "@LISTAR <pasta>\n" ..
      "@LER <arq>\n" ..
      "@ESCREVER <arq>\n" ..
      "<conteudo>\n" ..
      "@FIM\n" ..
      "@MOVER <orig> -> <dest>\n" ..
      "Gere .txt/.md/.csv se pedido. Sem comandos, responda normal.\n"
  end

  local corpoExtra = ""
  if contextoExtra and contextoExtra ~= "" then
    corpoExtra = "[FS] " .. contextoExtra .. "\n"
  end

  local atual = corpoExtra .. "Usuario: " .. novaPergunta .. "\nAssistente:"
  local fixo = cabecalho .. atual

  if #fixo >= MAX_PROMPT then
    local disp = MAX_PROMPT - #cabecalho - 25
    if disp < 60 then
      return string.sub(fixo, 1, MAX_PROMPT)
    end
    local pergCurta = string.sub(novaPergunta, 1, math.max(40, disp - #corpoExtra))
    local extraCurto = string.sub(corpoExtra, 1, math.max(0, disp - #pergCurta))
    return string.sub(cabecalho .. extraCurto .. "Usuario: " .. pergCurta .. "\nAssistente:", 1, MAX_PROMPT)
  end

  local partes = {}
  local usado = #fixo

  for i = #conv.historico, 1, -1 do
    local item = conv.historico[i]
    if item.autor == "voce" or item.autor == "ia" then
      local tag = (item.autor == "voce") and "Usuario: " or "Assistente: "
      local txt = item.texto
      if #txt > 220 then
        txt = string.sub(txt, 1, 217) .. "..."
      end
      local bloco = tag .. txt .. "\n"
      if usado + #bloco <= MAX_PROMPT then
        table.insert(partes, 1, bloco)
        usado = usado + #bloco
      else
        break
      end
    end
  end

  if cabecalho ~= "" then
    table.insert(partes, 1, cabecalho)
  end
  table.insert(partes, atual)
  return table.concat(partes)
end

-- Interpreta e executa comandos @LISTAR / @LER / @ESCREVER / @MOVER da IA no modo Cowork
local function processarAcoesCowork(self, nitro, resposta)
  local conv = getConversaAtiva(self)
  local s = string.gsub(tostring(resposta or ""), "\r\n", "\n")
  s = string.gsub(s, "\r", "\n") .. "\n"

  local linhasTexto = {}
  local resultadosFS = {}
  local precisaContinuar = false
  local executouAlgo = false

  local emEscrita = false
  local arqEscrita = nil
  local bufferEscrita = {}

  for linha in string.gmatch(s, "([^\n]*)\n") do
    if emEscrita then
      if string.match(linha, "^%s*@FIM%s*$") then
        local conteudo = table.concat(bufferEscrita, "\n")
        local ok, info = fsEscrever(nitro, conv, arqEscrita, conteudo)
        executouAlgo = true
        if ok then
          local msg = "Salvo: " .. tostring(info) .. " (" .. tostring(#conteudo) .. " B)"
          addHistorico(self, "fs", msg)
          table.insert(resultadosFS, msg)
        else
          local msg = "Erro ao salvar " .. tostring(arqEscrita) .. ": " .. tostring(info)
          addHistorico(self, "fs", msg)
          table.insert(resultadosFS, msg)
        end
        emEscrita = false
        arqEscrita = nil
        bufferEscrita = {}
      else
        table.insert(bufferEscrita, linha)
      end
    else
      local pasta = string.match(linha, "^%s*@LISTAR%s*(.-)%s*$")
      local arqLer = string.match(linha, "^%s*@LER%s+(.+)%s*$")
      local arqEsc = string.match(linha, "^%s*@ESCREVER%s+(.+)%s*$")
      local orig, dest = string.match(linha, "^%s*@MOVER%s+(.-)%s*%->%s*(.-)%s*$")

      if pasta ~= nil and string.match(linha, "^%s*@LISTAR") then
        local lista, err = fsListar(nitro, conv, pasta)
        executouAlgo = true
        precisaContinuar = true
        if lista then
          local resumo = (#lista > 0) and table.concat(lista, ", ") or "(pasta vazia)"
          addHistorico(self, "fs", "Pasta '" .. (pasta ~= "" and pasta or ".") .. "': " .. resumo)
          table.insert(resultadosFS, "LISTAR(" .. (pasta ~= "" and pasta or ".") .. "): " .. string.sub(resumo, 1, 350))
        else
          addHistorico(self, "fs", "Erro ao listar: " .. tostring(err))
          table.insert(resultadosFS, "ERRO LISTAR: " .. tostring(err))
        end

      elseif arqLer then
        local conteudo, err = fsLer(nitro, conv, arqLer)
        executouAlgo = true
        precisaContinuar = true
        if conteudo then
          addHistorico(self, "fs", "Lido: " .. arqLer .. " (" .. tostring(#conteudo) .. " B)")
          table.insert(resultadosFS, "CONTEUDO(" .. arqLer .. "): " .. string.sub(conteudo, 1, 450))
        else
          addHistorico(self, "fs", "Erro ao ler " .. arqLer .. ": " .. tostring(err))
          table.insert(resultadosFS, "ERRO LER(" .. arqLer .. "): " .. tostring(err))
        end

      elseif arqEsc then
        emEscrita = true
        arqEscrita = string.match(arqEsc, "^%s*(.-)%s*$")
        bufferEscrita = {}

      elseif orig and dest then
        local ok, info = fsMover(nitro, conv, orig, dest)
        executouAlgo = true
        if ok then
          local msg = "Movido: " .. tostring(info)
          addHistorico(self, "fs", msg)
          table.insert(resultadosFS, msg)
        else
          local msg = "Erro ao mover: " .. tostring(info)
          addHistorico(self, "fs", msg)
          table.insert(resultadosFS, msg)
        end

      else
        table.insert(linhasTexto, linha)
      end
    end
  end

  if emEscrita and arqEscrita then
    local conteudo = table.concat(bufferEscrita, "\n")
    local ok, info = fsEscrever(nitro, conv, arqEscrita, conteudo)
    executouAlgo = true
    if ok then
      addHistorico(self, "fs", "Salvo: " .. tostring(info) .. " (" .. tostring(#conteudo) .. " B)")
    else
      addHistorico(self, "fs", "Erro ao salvar " .. tostring(arqEscrita) .. ": " .. tostring(info))
    end
  end

  local textoLimpo = string.match(table.concat(linhasTexto, "\n"), "^%s*(.-)%s*$") or ""
  return textoLimpo, executouAlgo, precisaContinuar, table.concat(resultadosFS, " | ")
end

-- Monta uma tabela simples das conversas, cortando as mais antigas para caber no limite
local function montarTabelaCfg(self)
  local lista = {}
  local tamanho = 0
  for _, conv in ipairs(self.sessao.conversas) do
    local itens = {}
    local t = #tostring(conv.nome or "") + 24
    for _, item in ipairs(conv.historico) do
      table.insert(itens, { autor = item.autor, texto = item.texto })
      t = t + #tostring(item.texto) + 16
    end
    table.insert(lista, {
      nome = conv.nome,
      modo = conv.modo or "chat",
      pastaAtual = conv.pastaAtual or "",
      historico = itens,
      tam = t
    })
    tamanho = tamanho + t
  end

  while tamanho > LIMITE_CFG and #lista > 1 do
    tamanho = tamanho - table.remove(lista).tam
  end

  local unica = lista[1]
  while tamanho > LIMITE_CFG and unica and #unica.historico > 1 do
    tamanho = tamanho - (#tostring(unica.historico[1].texto) + 16)
    table.remove(unica.historico, 1)
  end

  local saida = { conversas = {} }
  for _, c in ipairs(lista) do
    table.insert(saida.conversas, {
      nome = c.nome,
      modo = c.modo,
      pastaAtual = c.pastaAtual,
      historico = c.historico
    })
  end
  return saida
end

local function escCfg(s)
  s = tostring(s or "")
  s = string.gsub(s, "%%", "%%25")
  s = string.gsub(s, "\\", "%%5C")
  s = string.gsub(s, "\"", "%%22")
  s = string.gsub(s, "'", "%%27")
  s = string.gsub(s, "\r", "")
  s = string.gsub(s, "\n", "%%0A")
  s = string.gsub(s, "\t", "%%09")
  s = string.gsub(s, "|", "%%7C")
  s = string.gsub(s, ";", "%%3B")
  return s
end

local function unescCfg(s)
  s = tostring(s or "")
  s = string.gsub(s, "%%3B", ";")
  s = string.gsub(s, "%%7C", "|")
  s = string.gsub(s, "%%09", "\t")
  s = string.gsub(s, "%%0A", "\n")
  s = string.gsub(s, "%%27", "'")
  s = string.gsub(s, "%%22", "\"")
  s = string.gsub(s, "%%5C", "\\")
  s = string.gsub(s, "%%25", "%%")
  return s
end

local function serializarCfg(tbl)
  local regs = {}
  for _, conv in ipairs(tbl.conversas or {}) do
    table.insert(regs, "C|" .. escCfg(conv.modo or "chat") .. "|" .. escCfg(conv.nome or "Conversa") .. "|" .. escCfg(conv.pastaAtual or ""))
    for _, item in ipairs(conv.historico or {}) do
      table.insert(regs, "M|" .. escCfg(item.autor or "info") .. "|" .. escCfg(item.texto or ""))
    end
  end
  return table.concat(regs, ";")
end

local function desserializarCfg(texto)
  local novas = {}
  local atual = nil
  for reg in string.gmatch(tostring(texto or "") .. ";", "([^;]*);") do
    if reg ~= "" then
      local tipo, a, b, c = string.match(reg, "^([^|]+)|([^|]*)|([^|]*)|?(.*)$")
      if tipo == "C" then
        atual = criarConversa(unescCfg(b), unescCfg(a))
        atual.autoNome = false
        atual.pastaAtual = unescCfg(c)
        table.insert(novas, atual)
      elseif tipo == "M" and atual then
        table.insert(atual.historico, { autor = unescCfg(a), texto = unescCfg(b) })
      end
    end
  end
  return novas
end

local function salvarDisco(self, nitro)
  nitro = nitro or self._nitro
  local ok, res, err = pcall(function()
    if not nitro or not nitro.cfg or not nitro.cfg.save then
      error("sem gravacao")
    end
    local plano = serializarCfg(montarTabelaCfg(self))
    return nitro.cfg.save(APP_CFG, { v = 1, d = plano })
  end)
  if not ok then return false, res end
  if res == false then return false, tostring(err or "false") end
  return true
end

local function carregarDisco(self, nitro)
  nitro = nitro or self._nitro
  local ok, dados = pcall(function()
    if not nitro or not nitro.cfg or not nitro.cfg.load then
      error("sem gravacao")
    end
    return nitro.cfg.load(APP_CFG)
  end)
  if not ok then return false, dados end
  if type(dados) ~= "table" then
    return false, "tipo=" .. type(dados) .. ":" .. string.sub(tostring(dados), 1, 20)
  end

  local novas = nil
  if type(dados.d) == "string" and dados.d ~= "" then
    novas = desserializarCfg(dados.d)
  elseif type(dados.conversas) == "table" and #dados.conversas > 0 then
    novas = {}
    for _, c in ipairs(dados.conversas) do
      local conv = criarConversa(c.nome or "Conversa", c.modo)
      conv.autoNome = false
      conv.pastaAtual = c.pastaAtual or ""
      for _, item in ipairs(c.historico or {}) do
        table.insert(conv.historico, { autor = item.autor, texto = tostring(item.texto or "") })
      end
      table.insert(novas, conv)
    end
  end

  if not novas or #novas == 0 then
    return false, "nada salvo ainda (d=" .. type(dados.d) .. ")"
  end
  self.sessao.conversas = novas
  self.sessao.ativaIdx = 1
  return true
end

local function truncar(texto, maxLen)
  if #texto <= maxLen then
    return texto
  end
  if maxLen <= 2 then
    return string.sub(texto, 1, maxLen)
  end
  return string.sub(texto, 1, maxLen - 2) .. ".."
end

-- Converte a resposta da IA em linhas ja formatadas (markdown simples)
local function formatarIA(texto, largura, c)
  local saida = {}
  local emCodigo = false
  local s = string.gsub(tostring(texto or ""), "\r\n", "\n")
  s = string.gsub(s, "\r", "\n")
  s = s .. "\n"

  for linha in string.gmatch(s, "([^\n]*)\n") do
    if string.match(linha, "^%s*```") then
      emCodigo = not emCodigo
    elseif emCodigo then
      for _, q in ipairs(quebrar("  " .. linha, largura)) do
        table.insert(saida, { texto = q, cor = c.ok, bg = c.panel, gutter = true })
      end
    else
      local cor = c.text
      local t = linha
      local titulo = string.match(t, "^%s*#+%s*(.-)%s*$")
      if titulo and string.match(t, "^%s*#") then
        t = titulo
        cor = c.accent
      else
        local ind, resto = string.match(t, "^(%s*)[%-%*]%s+(.*)$")
        if ind then
          t = ind .. "- " .. resto
        end
      end
      t = string.gsub(t, "%*%*", "")
      t = string.gsub(t, "`", "")
      for _, q in ipairs(quebrar(t, largura)) do
        table.insert(saida, { texto = q, cor = cor, bg = c.bg, gutter = true })
      end
    end
  end

  while #saida > 1 and saida[#saida].texto == "" do
    table.remove(saida)
  end
  return saida
end

-- Linha (relativa) onde comecam as sugestoes na tela inicial
local function linhaSugestao(h, i)
  local altHist = (h - 3) - 3 + 1
  return 3 + math.max(1, math.floor(altHist / 2) - 4) + 7 + i
end

local function desenhar(self, nitro)
  nitro = nitro or self._nitro
  if type(nitro) ~= "table" or type(nitro.colors) ~= "table" or type(nitro.rect) ~= "function" or type(nitro.put) ~= "function" then
    return
  end
  local ox, oy = self.x or 0, self.y or 0
  local w, h = self.w or 78, self.h or 24
  local c = nitro.colors
  local s = self.sessao
  local conv = getConversaAtiva(self)
  local isCowork = (conv.modo == "cowork")

  local barraW = (s.mostrarBarra and w >= 50) and 22 or 0
  local chatX = ox + 1 + barraW
  local chatW = w - barraW

  nitro.rect(ox + 1, oy + 1, w, h, c.bg)

  -- Cabecalho
  nitro.rect(ox + 1, oy + 1, w, 1, c.panel)
  local btnBarra = s.mostrarBarra and "[<]" or "[>]"
  nitro.put(ox + 2, oy + 1, btnBarra, c.dim, c.panel, 3)
  nitro.put(ox + 6, oy + 1, "* NITRO IA", c.accent, c.panel, 10)

  local modoTag = isCowork and "[COWORK]" or "[CHAT]"
  local modoCor = isCowork and c.warn or c.ok
  nitro.put(ox + 17, oy + 1, modoTag, modoCor, c.panel, #modoTag)

  local badge = " ONLINE "
  local badgeCor = c.ok
  if self.statusFS then
    badge = " LENDO FS... "
    badgeCor = c.accent
  elseif self.ocupado then
    badge = " PENSANDO... "
    badgeCor = c.warn
  elseif self.rolagem > 0 then
    badge = " ROLAGEM +" .. tostring(self.rolagem) .. " "
    badgeCor = c.dim
  end
  nitro.put(ox + w - #badge, oy + 1, badge, badgeCor, c.panel, #badge)

  local inicioTitulo = 17 + #modoTag + 1
  local espacoTitulo = w - inicioTitulo - #badge - 1
  if espacoTitulo >= 8 then
    nitro.put(ox + inicioTitulo, oy + 1, "| " .. truncar(conv.nome, espacoTitulo - 2), c.text, c.panel, espacoTitulo)
  end

  -- Barra lateral
  if barraW > 0 then
    nitro.rect(ox + 1, oy + 2, barraW - 1, h - 3, c.panel)

    nitro.rect(ox + 2, oy + 2, barraW - 3, 1, c.barbg)
    nitro.put(ox + 2, oy + 2, " + Nova conversa", c.accent, c.barbg, barraW - 3)

    nitro.put(ox + 2, oy + 3, "-- RECENTES --", c.dim, c.panel, barraW - 3)

    local maxItens = (h - 3) - 4 + 1
    for i = 1, math.min(#s.conversas, maxItens) do
      local item = s.conversas[i]
      local py = oy + 3 + i
      local ativa = (i == s.ativaIdx)
      local bgItem = ativa and c.barbg or c.panel
      local fgItem = ativa and c.text or c.dim
      local prefixModo = (item.modo == "cowork") and "*" or " "
      if ativa then
        nitro.rect(ox + 2, py, barraW - 3, 1, bgItem)
        nitro.put(ox + 2, py, ">" .. prefixModo .. truncar(item.nome, barraW - 9), fgItem, bgItem, barraW - 6)
        nitro.put(ox + barraW - 3, py, "[x]", c.err, bgItem, 3)
      else
        nitro.put(ox + 2, py, " " .. prefixModo .. truncar(item.nome, barraW - 7), fgItem, bgItem, barraW - 3)
      end
    end

    for y = 2, h - 2 do
      nitro.put(ox + barraW, oy + y, "|", c.dim, c.bg, 1)
    end
  end

  -- Area do chat
  local largHist = chatW - 3
  local altHist = (h - 3) - 3 + 1

  if #conv.historico == 0 then
    local cy = oy + 3 + math.max(1, math.floor(altHist / 2) - 4)
    local sugs = isCowork and SUGESTOES_COWORK or SUGESTOES_CHAT
    local tituloBox = isCowork and "| NITRO IA COWORK |" or "|   * NITRO  IA   |"
    local saudacao = isCowork
      and "Modo Cowork: le, edita e organiza seus arquivos."
      or "Ola! Como posso ajudar hoje?"

    nitro.put(chatX + 2, cy,     "+-----------------+", c.accent, c.bg, largHist)
    nitro.put(chatX + 2, cy + 1, tituloBox, c.accent, c.bg, largHist)
    nitro.put(chatX + 2, cy + 2, "+-----------------+", c.accent, c.bg, largHist)
    nitro.put(chatX + 2, cy + 4, truncar(saudacao, largHist), c.text, c.bg, largHist)
    nitro.put(chatX + 2, cy + 6, "Experimente perguntar:", c.dim, c.bg, largHist)
    for i, sug in ipairs(sugs) do
      local py = oy + linhaSugestao(h, i - 1)
      nitro.rect(chatX + 2, py, math.min(#sug + 4, largHist), 1, c.barbg)
      nitro.put(chatX + 2, py, " > " .. truncar(sug, largHist - 6), c.text, c.barbg, math.min(#sug + 4, largHist))
    end
  else
    local linhasRender = {}

    for idx, item in ipairs(conv.historico) do
      if item.autor == "voce" then
        local quebradas = quebrar(item.texto, largHist - 5)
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
        table.insert(linhasRender, { texto = "* Nitro IA", cor = c.accent, bg = c.bg })
        for _, l in ipairs(formatarIA(item.texto, largHist - 4, c)) do
          table.insert(linhasRender, l)
        end
        table.insert(linhasRender, { texto = "", cor = c.bg, bg = c.bg })

      elseif item.autor == "fs" then
        for _, linha in ipairs(quebrar("[FS] " .. item.texto, largHist)) do
          table.insert(linhasRender, { texto = linha, cor = c.ok, bg = c.bg })
        end
        if idx < #conv.historico then
          table.insert(linhasRender, { texto = "", cor = c.bg, bg = c.bg })
        end

      else
        for _, linha in ipairs(quebrar("[i] " .. item.texto, largHist)) do
          table.insert(linhasRender, { texto = linha, cor = c.dim, bg = c.bg })
        end
        if idx < #conv.historico then
          table.insert(linhasRender, { texto = "", cor = c.bg, bg = c.bg })
        end
      end
    end

    if #linhasRender > 0 and linhasRender[#linhasRender].texto == "" then
      table.remove(linhasRender)
    end

    if self.ocupado then
      table.insert(linhasRender, { texto = "", cor = c.bg, bg = c.bg })
      table.insert(linhasRender, { texto = "* Nitro IA", cor = c.accent, bg = c.bg })
      table.insert(linhasRender, {
        texto = self.statusFS and "Acessando arquivos..." or "Pensando...",
        cor = c.warn,
        bg = c.bg,
        gutter = true
      })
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
      if linha.gutter then
        if linha.bg ~= c.bg then
          nitro.rect(chatX + 3, py, chatW - 5, 1, linha.bg)
        end
        nitro.put(chatX + 1, py, "|", c.accent, c.bg, 1)
        nitro.put(chatX + 3, py, linha.texto, linha.cor, linha.bg, largHist - 2)
      else
        if linha.bg ~= c.bg then
          nitro.rect(chatX + 1, py, chatW - 2, 1, linha.bg)
        end
        nitro.put(chatX + 1, py, linha.texto, linha.cor, linha.bg, largHist)
      end
    end

    if total > altHist then
      local thumbH = math.max(1, math.floor(altHist * altHist / total))
      local frac = (maxRolagem - self.rolagem) / maxRolagem
      local thumbTop = math.floor(frac * (altHist - thumbH))
      for i = 0, altHist - 1 do
        local isThumb = (i >= thumbTop and i < thumbTop + thumbH)
        nitro.put(ox + w, oy + 3 + i, isThumb and "#" or "|", isThumb and c.accent or c.dim, c.bg, 1)
      end
    end
  end

  -- Linha separadora acima da entrada
  nitro.put(chatX + 1, oy + h - 3, string.rep("-", math.max(1, chatW - 1)), c.dim, c.bg, chatW - 1)

  -- Caixa de entrada
  nitro.rect(chatX + 1, oy + h - 2, chatW - 1, 1, c.barbg)
  local contador = tostring(#self.entrada) .. "/" .. tostring(MAX_PROMPT) .. " "
  local maxVis = math.max(8, chatW - #contador - 6)
  nitro.put(chatX + 2, oy + h - 2, ">", c.accent, c.barbg, 1)
  if #self.entrada == 0 then
    local dica = isCowork and "Peca para ler, organizar ou criar..." or "Pergunte alguma coisa..."
    nitro.put(chatX + 4, oy + h - 2, truncar(dica, maxVis), c.dim, c.barbg, maxVis)
  else
    local visEntrada = self.entrada
    if #visEntrada > maxVis then
      visEntrada = string.sub(visEntrada, #visEntrada - maxVis + 1)
    end
    nitro.put(chatX + 4, oy + h - 2, visEntrada .. "_", c.text, c.barbg, maxVis + 1)
  end
  local contCor = (#self.entrada > 900) and c.warn or c.dim
  nitro.put(ox + w - #contador, oy + h - 2, contador, contCor, c.barbg, #contador)

  -- Status e atalhos
  nitro.put(ox + 2, oy + h - 1, self.msg or "", self.msgCor or c.dim, c.bg, w - 2)
  nitro.put(ox + 2, oy + h, "Enter envia | Ctrl+Ins cola | Tab barra | Setas rolam | /ajuda | Esc sai", c.dim, c.bg, w - 2)
end

local function tratarComando(self, texto, nitro)
  nitro = nitro or self._nitro
  local c = getCores(nitro)
  local cmd, arg = string.match(texto, "^(%S+)%s*(.*)$")
  cmd = string.lower(cmd or "")
  arg = string.match(arg or "", "^%s*(.-)%s*$") or ""

  if cmd == "/novo" or cmd == "/nova" then
    novaConversa(self, nitro)
    return true

  elseif cmd == "/modo" then
    local alvo = string.lower(arg)
    if alvo == "" or alvo == "chat" or alvo == "cowork" then
      alternarModo(self, nitro, alvo ~= "" and alvo or nil)
    else
      self.msg = "Use: /modo chat ou /modo cowork"
      self.msgCor = c.warn
    end
    return true

  elseif cmd == "/cowork" then
    alternarModo(self, nitro, "cowork")
    return true

  elseif cmd == "/chat" then
    alternarModo(self, nitro, "chat")
    return true

  elseif cmd == "/copiar" then
    copiarUltimaResposta(self, nitro, string.lower(arg) == "tudo")
    return true

  elseif cmd == "/pasta" then
    local conv = getConversaAtiva(self)
    if arg == "" then
      addHistorico(self, "fs", "Pasta atual: " .. (conv.pastaAtual ~= "" and conv.pastaAtual or "(raiz autorizada)"))
    else
      conv.pastaAtual = (arg == "." or arg == "/") and "" or arg
      addHistorico(self, "fs", "Pasta atual definida: " .. (conv.pastaAtual ~= "" and conv.pastaAtual or "(raiz autorizada)"))
    end
    self.rolagem = 0
    self.msg = "Pasta atualizada."
    self.msgCor = c.ok
    return true

  elseif cmd == "/ls" or cmd == "/listar" then
    local conv = getConversaAtiva(self)
    local lista, err = fsListar(nitro, conv, arg)
    if lista then
      local resumo = (#lista > 0) and table.concat(lista, ", ") or "(pasta vazia)"
      addHistorico(self, "fs", "Arquivos: " .. resumo)
      self.msg = "Listagem concluida."
      self.msgCor = c.ok
    else
      addHistorico(self, "info", "Erro FS: " .. tostring(err))
      self.msg = tostring(err)
      self.msgCor = c.err
    end
    self.rolagem = 0
    return true

  elseif cmd == "/ler" then
    if arg == "" then
      self.msg = "Use: /ler <arquivo>"
      self.msgCor = c.warn
      return true
    end
    local conv = getConversaAtiva(self)
    local conteudo, err = fsLer(nitro, conv, arg)
    if conteudo then
      addHistorico(self, "fs", "Conteudo de " .. arg .. ":\n" .. conteudo)
      self.msg = "Arquivo lido (" .. tostring(#conteudo) .. " B)."
      self.msgCor = c.ok
    else
      addHistorico(self, "info", "Erro FS: " .. tostring(err))
      self.msg = tostring(err)
      self.msgCor = c.err
    end
    self.rolagem = 0
    return true

  elseif cmd == "/mover" then
    local orig, dest = string.match(arg, "^(%S+)%s+(%S+)$")
    if not orig or not dest then
      self.msg = "Use: /mover <origem> <destino>"
      self.msgCor = c.warn
      return true
    end
    local conv = getConversaAtiva(self)
    local ok, info = fsMover(nitro, conv, orig, dest)
    if ok then
      addHistorico(self, "fs", "Movido: " .. tostring(info))
      self.msg = "Arquivo movido."
      self.msgCor = c.ok
    else
      addHistorico(self, "info", "Erro FS: " .. tostring(info))
      self.msg = tostring(info)
      self.msgCor = c.err
    end
    self.rolagem = 0
    return true

  elseif cmd == "/exportar" then
    if arg == "" then
      self.msg = "Use: /exportar <arquivo.txt|csv|md>"
      self.msgCor = c.warn
      return true
    end
    local conv = getConversaAtiva(self)
    local ultimaIA = nil
    for i = #conv.historico, 1, -1 do
      if conv.historico[i].autor == "ia" then
        ultimaIA = conv.historico[i].texto
        break
      end
    end
    if not ultimaIA then
      self.msg = "Nenhuma resposta da IA para exportar."
      self.msgCor = c.warn
      return true
    end
    local ok, info = fsEscrever(nitro, conv, arg, ultimaIA)
    if ok then
      addHistorico(self, "fs", "Exportado: " .. tostring(info) .. " (" .. tostring(#ultimaIA) .. " B)")
      self.msg = "Exportado com sucesso."
      self.msgCor = c.ok
    else
      addHistorico(self, "info", "Erro FS: " .. tostring(info))
      self.msg = tostring(info)
      self.msgCor = c.err
    end
    self.rolagem = 0
    return true

  elseif cmd == "/limpar" then
    local conv = getConversaAtiva(self)
    conv.historico = {}
    conv.nome = "Nova conversa"
    conv.autoNome = true
    self.rolagem = 0
    self.msg = "Conversa limpa."
    self.msgCor = c.ok
    return true

  elseif cmd == "/renomear" or cmd == "/titulo" then
    if arg == "" then
      self.msg = "Use: /renomear <nome>"
      self.msgCor = c.warn
    else
      local conv = getConversaAtiva(self)
      conv.nome = arg
      conv.autoNome = false
      self.msg = "Conversa renomeada."
      self.msgCor = c.ok
    end
    return true

  elseif cmd == "/apagar" then
    apagarAtiva(self, nitro)
    return true

  elseif cmd == "/barra" then
    self.sessao.mostrarBarra = not self.sessao.mostrarBarra
    self.msg = self.sessao.mostrarBarra and "Barra exibida." or "Barra oculta."
    self.msgCor = c.dim
    return true

  elseif cmd == "/salvar" then
    local ok, err = salvarDisco(self, nitro)
    if ok then
      self.msg = "Historico salvo (max. 16 KB)."
      self.msgCor = c.ok
    else
      self.msg = "Nao foi possivel salvar: " .. tostring(err)
      self.msgCor = c.dim
    end
    return true

  elseif cmd == "/carregar" then
    local ok, err = carregarDisco(self, nitro)
    if ok then
      self.rolagem = 0
      self.msg = "Historico carregado."
      self.msgCor = c.ok
    else
      self.msg = "Nao foi possivel carregar: " .. tostring(err)
      self.msgCor = c.dim
    end
    return true

  elseif cmd == "/ajuda" then
    addHistorico(
      self,
      "info",
      "Comandos: /modo <chat|cowork>, /copiar [tudo], /novo, /renomear <nome>, /apagar, /limpar, /barra, /salvar, /carregar. " ..
      "Cowork (nitro.fs): /ls [pasta], /pasta <dir>, /ler <arq>, /mover <orig> <dest>, /exportar <arq>."
    )
    self.rolagem = 0
    self.msg = "Ajuda exibida."
    self.msgCor = c.dim
    return true
  end

  return false
end

local function enviarPergunta(self, nitro)
  nitro = nitro or self._nitro
  local c = getCores(nitro)

  if self.ocupado then
    self.msg = "Aguarde a resposta anterior."
    self.msgCor = c.warn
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

  addHistorico(self, "voce", texto)
  self.entrada = ""
  self.rolagem = 0
  self.ocupado = true
  self.statusFS = false
  self.msg = "Pensando..."
  self.msgCor = c.dim
  desenhar(self, nitro)

  local contextoFS = ""
  local passos = (conv.modo == "cowork") and MAX_PASSOS_COWORK or 1

  for passo = 1, passos do
    if type(nitro) ~= "table" or type(nitro.ia) ~= "function" then
      local msgErro = "API nitro.ia indisponivel."
      addHistorico(self, "info", "Erro: " .. msgErro)
      self.msg = msgErro
      self.msgCor = c.err
      break
    end
    local prompt = montarPrompt(self, texto, contextoFS)
    local resposta, erro = nitro.ia(prompt)

    if not resposta then
      local msgErro = tostring(erro or "falha desconhecida")
      addHistorico(self, "info", "Erro: " .. msgErro)
      self.msg = msgErro
      self.msgCor = c.err
      break
    end

    if conv.modo == "cowork" then
      self.statusFS = true
      self.msg = "Executando acoes Cowork..."
      desenhar(self, nitro)

      local textoLimpo, executou, continuar, resumoFS = processarAcoesCowork(self, nitro, resposta)
      self.statusFS = false

      if textoLimpo ~= "" then
        addHistorico(self, "ia", textoLimpo)
      end

      if continuar and passo < passos then
        contextoFS = resumoFS
        texto = "Continue com base no resultado [FS] acima."
        self.msg = "Analisando arquivos..."
        desenhar(self, nitro)
      else
        self.msg = executou and "Cowork concluido." or "Pronto."
        self.msgCor = c.ok
        break
      end
    else
      addHistorico(self, "ia", resposta)
      self.msg = "Pronto."
      self.msgCor = c.ok
      break
    end
  end

  self.rolagem = 0
  self.statusFS = false
  self.ocupado = false
end

return {
  title = "Nitro IA",
  w = 78,
  h = 24,

  body = function(self, nitro)
    initEstado(self, nitro)
    desenhar(self, nitro or self._nitro)
  end,

  onKey = function(self, char, code, nitro)
    initEstado(self, nitro)
    nitro = nitro or self._nitro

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
    elseif type(char) == "string" and #char > 0 then
      colarTexto(self, char, nitro)
      return true
    elseif type(char) == "number" and char >= 32 and char <= 126 then
      if not self.ocupado and #self.entrada < MAX_PROMPT then
        self.entrada = self.entrada .. string.char(char)
      end
      return true
    end

    return true
  end,

  onClipboard = function(self, texto, nitro)
    initEstado(self, nitro)
    colarTexto(self, texto, nitro or self._nitro)
    return true
  end,

  onPaste = function(self, texto, nitro)
    initEstado(self, nitro)
    colarTexto(self, texto, nitro or self._nitro)
    return true
  end,

  onTouch = function(self, x, y, nitro)
    initEstado(self, nitro)
    nitro = nitro or self._nitro
    if self.ocupado then
      return true
    end

    local c = getCores(nitro)
    local ox, oy = self.x or 0, self.y or 0
    local w, h = self.w or 78, self.h or 24
    local rx, ry = x - ox, y - oy
    if rx < 1 or ry < 1 then
      rx, ry = x, y
    end

    if ry == 1 then
      if rx >= 2 and rx <= 5 then
        self.sessao.mostrarBarra = not self.sessao.mostrarBarra
        return true
      elseif rx >= 17 and rx <= 25 then
        alternarModo(self, nitro)
        return true
      end
    end

    local barraW = (self.sessao.mostrarBarra and w >= 50) and 22 or 0
    if barraW > 0 and rx >= 1 and rx < barraW then
      if ry == 2 then
        novaConversa(self, nitro)
        return true
      elseif ry >= 4 and ry <= h - 3 then
        local idx = ry - 3
        if idx >= 1 and idx <= #self.sessao.conversas then
          if idx == self.sessao.ativaIdx and rx >= barraW - 4 then
            apagarAtiva(self, nitro)
          else
            self.sessao.ativaIdx = idx
            self.rolagem = 0
            self.msg = "Conversa: " .. self.sessao.conversas[idx].nome
            self.msgCor = c.dim
          end
        end
        return true
      end
      return true
    end

    -- Sugestoes da tela inicial
    local conv = getConversaAtiva(self)
    if #conv.historico == 0 then
      local sugs = (conv.modo == "cowork") and SUGESTOES_COWORK or SUGESTOES_CHAT
      for i, sug in ipairs(sugs) do
        if ry == linhaSugestao(h, i - 1) and rx > barraW then
          self.entrada = sug
          enviarPergunta(self, nitro)
          return true
        end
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
      if type(nitro) ~= "table" or type(nitro.ia) ~= "function" then
        return "API nitro.ia indisponivel"
      end
      local resposta, erro = nitro.ia(texto)
      if resposta then
        return resposta
      end
      return tostring(erro or "falha desconhecida")
    end,
  },
}
