-- name: Lua Fixer
-- desc: Analisa scripts Lua com a IA local (erros, nil, APIs proibidas, memoria)
-- ver: 3.0
-- LIMITES:
-- - Le arquivos so de /Download/ e /apps/. Nao grava nada.
-- - Usa nitro.ia(prompt): prompt maximo 1000 caracteres, por isso o codigo
--   e analisado em pedacos de ate 560 caracteres (um pedido de cada vez).
-- - Teclas: digite/cole e Enter (modo Colar) ou caminho e Enter (modo Arquivo).
--   F1 troca modo, F2 limpa, F3 exemplo, F4 filtro, Setas/PgUp/PgDn/Home/End rolam, Esc fecha.

local MAX_PROMPT = 1000
local TAM_TRECHO = 560
local MAX_SAIDA = 360
local MAX_ENTRADA = 8000
local MAX_CAMINHO = 256
local LARGURA = 54

local INSTRUCAO = "Analise este trecho Lua 5.2 do OpenComputers. Ambiente restrito: " ..
  "sem require, io, os, component, computer, load, debug. Liste erros de sintaxe, " ..
  "variaveis nil, chamadas a funcoes inexistentes e uso excessivo de memoria. " ..
  "Formato: linha - problema - correcao. Seja curto.\n"

local APIS_PROIBIDAS = {
  "require", "io", "os", "component", "computer", "load", "loadstring", "debug"
}

local FILTROS = { "todos", "err", "warn" }
local FILTRO_ROTULO = {
  todos = "TODOS",
  err   = "ERROS",
  warn  = "AVISOS+",
}

local EXEMPLO_LUA = table.concat({
  "local x = 10",
  "local f = require('filesystem')",
  "if x > 5 then",
  "  print(valorNaoDefinido + 1)",
  "end",
}, "\n")

-- Remove strings literais e comentarios de linha para evitar falsos positivos
local function limparLinha(linha)
  local s = linha:gsub("\\.", "  ")
  s = s:gsub('"[^"]*"', '""')
  s = s:gsub("'[^']*'", "''")
  s = s:gsub("%-%-.*$", "")
  return s
end

-- Conta linhas de um texto
local function contarLinhas(texto)
  if type(texto) ~= "string" or texto == "" then return 0 end
  local n = 1
  for _ in texto:gmatch("\n") do n = n + 1 end
  return n
end

-- Trunca texto com reticencias se passar do limite
local function truncar(texto, limite)
  texto = tostring(texto or "")
  if limite <= 0 then return "" end
  if #texto <= limite then return texto end
  if limite <= 3 then return texto:sub(1, limite) end
  return texto:sub(1, limite - 3) .. "..."
end

-- Formata tamanho em bytes de forma compacta
local function formatarBytes(b)
  if b >= 1024 then
    return string.format("%.1fKB", b / 1024)
  end
  return string.format("%dB", b)
end

-- Quebra o codigo em pedacos de ate TAM_TRECHO, preservando faixa de linhas real
local function dividir(codigo)
  local pedacos, atual = {}, ""
  local linhaNum, chunkIni, chunkFim = 0, 1, 1

  for linha in (codigo .. "\n"):gmatch("([^\n]*)\n") do
    linhaNum = linhaNum + 1
    while #linha > TAM_TRECHO do
      if atual ~= "" then
        table.insert(pedacos, { texto = atual, ini = chunkIni, fim = chunkFim })
        atual = ""
      end
      table.insert(pedacos, {
        texto = linha:sub(1, TAM_TRECHO),
        ini = linhaNum,
        fim = linhaNum,
      })
      linha = linha:sub(TAM_TRECHO + 1)
      chunkIni = linhaNum
    end

    if atual == "" then
      atual = linha
      chunkIni = linhaNum
      chunkFim = linhaNum
    elseif #atual + #linha + 1 > TAM_TRECHO then
      table.insert(pedacos, { texto = atual, ini = chunkIni, fim = chunkFim })
      atual = linha
      chunkIni = linhaNum
      chunkFim = linhaNum
    else
      atual = atual .. "\n" .. linha
      chunkFim = linhaNum
    end
  end

  if atual ~= "" then
    table.insert(pedacos, { texto = atual, ini = chunkIni, fim = chunkFim })
  end
  return pedacos, linhaNum
end

-- Quebra um texto em linhas dentro da largura da area de saida
local function quebrar(texto, largura)
  largura = math.max(1, largura)
  local linhas = {}
  for linha in (tostring(texto) .. "\n"):gmatch("([^\n]*)\n") do
    while #linha > largura do
      local corte = largura
      local e = linha:sub(1, largura):match(".*()%s")
      if e and e > 1 then corte = e - 1 end
      table.insert(linhas, linha:sub(1, corte))
      linha = linha:sub(corte + 1):gsub("^%s+", "")
    end
    table.insert(linhas, linha)
  end
  return linhas
end

-- Caminho so pode ser /Download/ ou /apps/, sem ".."
local function caminhoValido(p)
  if type(p) ~= "string" or p == "" or #p > MAX_CAMINHO then return false end
  if p:find("%.%.", 1) then return false end
  return p:sub(1, 10) == "/Download/" or p:sub(1, 6) == "/apps/"
end

-- Adiciona um item estruturado a saida
local function adicionarSaida(self, texto, cor, kind, tag)
  self.saida = self.saida or {}
  kind = kind or "item"

  if kind == "head" or kind == "sub" then
    table.insert(self.saida, {
      t = tostring(texto),
      c = cor or "accent",
      kind = kind,
      tag = "",
    })
  else
    local partes = quebrar(texto, LARGURA)
    for i, l in ipairs(partes) do
      table.insert(self.saida, {
        t = l,
        c = cor or "text",
        kind = kind,
        tag = (i == 1) and (tag or "   ") or "   ",
      })
    end
  end

  while #self.saida > MAX_SAIDA do
    table.remove(self.saida, 1)
  end
  self.rolagem = 0
end

-- Classifica uma linha da resposta da IA para cor, tipo e selo lateral
local function classificarLinha(linha)
  local low = linha:lower()
  if low:find("erro") or low:find("sintaxe") or low:find("proibid") or low:find("inexistent") or low:find("falha") then
    return "err", "err", "ERR"
  elseif low:find("nil") or low:find("memoria") or low:find("aviso") or low:find("cuidado") or low:find("risco") then
    return "warn", "warn", "WRN"
  elseif low:find("sem problemas") or low:find("nenhum erro") or low:find("tudo ok") or low:find("correto") then
    return "ok", "ok", "OK "
  end
  return "text", "info", "   "
end

-- Verificacao local instantanea: APIs proibidas + balanco basico de delimitadores
local function preVerificar(codigo)
  local achados = {}
  local num = 0
  local par, col, cha = 0, 0, 0

  for linha in (codigo .. "\n"):gmatch("([^\n]*)\n") do
    num = num + 1
    local limpa = limparLinha(linha)

    for _, api in ipairs(APIS_PROIBIDAS) do
      if limpa:find("%f[%w_]" .. api .. "%f[^%w_]") then
        table.insert(achados, {
          linha = num,
          tipo = "err",
          msg = string.format("L%d - API '%s' nao permitida no ambiente", num, api),
        })
      end
    end

    for ch in limpa:gmatch("[%(%)%[%]%{%}]") do
      if ch == "(" then par = par + 1
      elseif ch == ")" then par = par - 1
      elseif ch == "[" then col = col + 1
      elseif ch == "]" then col = col - 1
      elseif ch == "{" then cha = cha + 1
      elseif ch == "}" then cha = cha - 1
      end
    end
  end

  if par ~= 0 then
    table.insert(achados, { linha = num, tipo = "err", msg = "Parenteses '()' desbalanceados no script" })
  end
  if col ~= 0 then
    table.insert(achados, { linha = num, tipo = "err", msg = "Colchetes '[]' desbalanceados no script" })
  end
  if cha ~= 0 then
    table.insert(achados, { linha = num, tipo = "err", msg = "Chaves '{}' desbalanceadas no script" })
  end

  return achados
end

-- Retorna lista filtrada conforme o filtro ativo (F4)
local function obterVisiveis(self)
  local todos = self.saida or {}
  local f = self.filtro or "todos"
  if f == "todos" then return todos end

  local res = {}
  for _, item in ipairs(todos) do
    if item.kind == "head" or item.kind == "sub" then
      table.insert(res, item)
    elseif f == "err" and item.kind == "err" then
      table.insert(res, item)
    elseif f == "warn" and (item.kind == "err" or item.kind == "warn") then
      table.insert(res, item)
    end
  end
  return res
end

-- Analisa um codigo: pre-verifica localmente, envia pedacos para a IA e formata a saida
local function analisar(self, nitro, codigo, origem)
  if self.ocupado then
    self.msg, self.msgCor = "Aguarde a analise atual terminar.", "warn"
    return
  end
  if type(nitro) ~= "table" or type(nitro.ia) ~= "function" then
    self.msg, self.msgCor = "API nitro.ia indisponivel neste ambiente.", "err"
    return
  end
  if codigo == nil or codigo:match("^%s*$") then
    self.msg, self.msgCor = "Nada para analisar. Cole codigo ou informe um arquivo.", "warn"
    return
  end

  local pedacos, totalLinhas = dividir(codigo)
  local avisosLocais = preVerificar(codigo)

  self.ocupado = true
  self.ultimoOrigem = origem
  self.filtro = "todos"
  self.progresso = { atual = 0, total = #pedacos, label = "Iniciando..." }
  self.stats = {
    linhas = totalLinhas,
    bytes = #codigo,
    partes = #pedacos,
    err = 0,
    warn = 0,
    ok = 0,
  }

  adicionarSaida(self, origem .. "  (" .. totalLinhas .. "L | " .. formatarBytes(#codigo) .. ")", "accent", "head")

  if #avisosLocais > 0 then
    adicionarSaida(self, "Pre-check local (" .. #avisosLocais .. " alerta(s))", "warn", "sub")
    for _, a in ipairs(avisosLocais) do
      if a.tipo == "err" then
        self.stats.err = self.stats.err + 1
        adicionarSaida(self, a.msg, "err", "err", "ERR")
      else
        self.stats.warn = self.stats.warn + 1
        adicionarSaida(self, a.msg, "warn", "warn", "WRN")
      end
    end
  else
    self.stats.ok = self.stats.ok + 1
    adicionarSaida(self, "Pre-check local: nenhuma API proibida ou bloco quebrado.", "ok", "ok", "OK ")
  end

  local falhou = false
  for i, p in ipairs(pedacos) do
    local cab = string.format("IA Parte %d/%d  [L%d-L%d]", i, #pedacos, p.ini, p.fim)
    self.progresso = { atual = i - 1, total = #pedacos, label = cab }
    self.msg = "Analisando " .. cab .. "..."
    self.msgCor = "warn"

    local prompt = INSTRUCAO .. string.format("[Linhas %d-%d]\n", p.ini, p.fim) .. p.texto
    if #prompt > MAX_PROMPT then prompt = prompt:sub(1, MAX_PROMPT) end

    local resposta, erro = nitro.ia(prompt)
    adicionarSaida(self, cab, "dim", "sub")

    if resposta then
      for linha in (tostring(resposta) .. "\n"):gmatch("([^\n]*)\n") do
        local limpa = linha:match("^%s*(.-)%s*$")
        if limpa ~= "" then
          local cor, kind, tag = classificarLinha(limpa)
          if kind == "err" then self.stats.err = self.stats.err + 1
          elseif kind == "warn" then self.stats.warn = self.stats.warn + 1
          elseif kind == "ok" then self.stats.ok = self.stats.ok + 1
          end
          adicionarSaida(self, limpa, cor, kind, tag)
        end
      end
    else
      self.stats.err = self.stats.err + 1
      adicionarSaida(self, "Falha na IA: " .. tostring(erro or "sem resposta"), "err", "err", "ERR")
      falhou = true
      break
    end
    self.progresso = { atual = i, total = #pedacos, label = cab }
  end

  self.ocupado = false
  self.progresso = nil
  if falhou then
    self.msg, self.msgCor = "Analise interrompida por erro na IA.", "err"
  elseif self.stats.err > 0 then
    self.msg = string.format("Concluido: %d erro(s) e %d aviso(s) encontrados.", self.stats.err, self.stats.warn)
    self.msgCor = "err"
  elseif self.stats.warn > 0 then
    self.msg = string.format("Concluido: nenhum erro critico, %d aviso(s).", self.stats.warn)
    self.msgCor = "warn"
  else
    self.msg, self.msgCor = "Concluido: codigo limpo (" .. #pedacos .. " parte(s)).", "ok"
  end
end

-- Le um arquivo permitido
local function lerArquivo(nitro, caminho)
  if not caminhoValido(caminho) then
    return nil, "Caminho permitido: /Download/... ou /apps/..."
  end
  if type(nitro) ~= "table" or type(nitro.readFile) ~= "function" then
    return nil, "API nitro.readFile indisponivel."
  end
  local ok, res = pcall(nitro.readFile, caminho)
  if not ok or type(res) ~= "string" then
    return nil, "Nao foi possivel ler o arquivo."
  end
  return res
end

-- Desenha uma pilula (badge) com preenchimento proprio
local function desenharPill(nitro, x, y, txt, fg, bg)
  nitro.rect(x, y, #txt, 1, bg)
  nitro.put(x, y, txt, fg, bg, #txt)
  return x + #txt
end

-- Desenha uma tecla de atalho estilizada no rodape
local function desenharTecla(nitro, x, y, tecla, rotulo, colTeclaFg, colTeclaBg, colTxt, colBar, maxX)
  local k = " " .. tecla .. " "
  local r = " " .. rotulo .. " "
  if x + #k + #r > maxX then return x end
  nitro.rect(x, y, #k, 1, colTeclaBg)
  nitro.put(x, y, k, colTeclaFg, colTeclaBg, #k)
  nitro.put(x + #k, y, r, colTxt, colBar, #r)
  return x + #k + #r
end

return {
  title = "Lua Fixer",
  w = 64,
  h = 24,

  body = function(self, nitro)
    if self.entrada == nil then
      self.entrada = ""
      self.modo = "colar"          -- "colar" ou "arquivo"
      self.filtro = "todos"        -- "todos", "err", "warn"
      self.saida = {}
      self.rolagem = 0
      self.ocupado = false
      self.progresso = nil
      self.stats = nil
      self.ultimoOrigem = nil
      self.msg, self.msgCor = "Pronto. Pressione F3 para exemplo ou cole seu codigo.", "dim"
    end
    if type(nitro) ~= "table" or type(nitro.colors) ~= "table" then return end

    local c = nitro.colors
    local bg     = c.bg
    local panel  = c.panel or bg
    local barbg  = c.barbg or panel
    local accent = c.accent or c.text
    local text   = c.text or accent
    local dim    = c.dim or text
    local okCol  = c.ok or accent
    local warn   = c.warn or accent
    local errCol = c.err or warn

    local mapaCor = {
      bg = bg, panel = panel, barbg = barbg, accent = accent,
      text = text, dim = dim, ok = okCol, warn = warn, err = errCol,
    }

    local w, h = self.w, self.h
    local ox, oy = self.x, self.y

    -- Fundo base
    nitro.rect(ox, oy, w, h, bg)

    -- =====================================================================
    -- LINHA 0: BARRA DE TITULO DO APP (Logo + Versao + Abas de Modo + Status)
    -- =====================================================================
    nitro.rect(ox, oy, w, 1, panel)
    local curX = ox + 1
    curX = desenharPill(nitro, curX, oy, " LUA FIXER ", bg, accent)
    nitro.put(curX + 1, oy, "v3.0", dim, panel, 4)

    -- Abas de modo centralizadas/direita
    local tabColar = " COLAR "
    local tabArq   = " ARQUIVO "
    local stTxt = self.ocupado and " * RODANDO " or " * PRONTO "
    local stBg  = self.ocupado and warn or okCol

    local direitaX = ox + w - #stTxt - 1
    desenharPill(nitro, direitaX, oy, stTxt, bg, stBg)

    local tabsX = direitaX - #tabColar - #tabArq - 2
    if tabsX > ox + 18 then
      if self.modo == "colar" then
        desenharPill(nitro, tabsX, oy, tabColar, bg, accent)
        desenharPill(nitro, tabsX + #tabColar + 1, oy, tabArq, dim, barbg)
      else
        desenharPill(nitro, tabsX, oy, tabColar, dim, barbg)
        desenharPill(nitro, tabsX + #tabColar + 1, oy, tabArq, bg, accent)
      end
    end

    -- =====================================================================
    -- LINHA 1: BARRA DE METRICAS / CONTEXTO E FILTRO
    -- =====================================================================
    nitro.rect(ox, oy + 1, w, 1, barbg)
    if self.stats then
      local origemTxt = truncar(self.ultimoOrigem or "trecho", 20)
      local meta = string.format(" %s | %dL %s", origemTxt, self.stats.linhas, formatarBytes(self.stats.bytes))
      nitro.put(ox + 1, oy + 1, meta, text, barbg, 32)

      -- Contadores de diagnostico + selo de filtro a direita
      local filtroTxt = "[" .. (FILTRO_ROTULO[self.filtro] or "TODOS") .. "]"
      local fX = ox + w - #filtroTxt - 1
      nitro.put(fX, oy + 1, filtroTxt, (self.filtro == "todos") and dim or accent, barbg, #filtroTxt)

      local eTxt = "E:" .. self.stats.err
      local wTxt = "W:" .. self.stats.warn
      local oTxt = "OK:" .. self.stats.ok
      local cX = fX - #oTxt - #wTxt - #eTxt - 4
      if cX > ox + 32 then
        nitro.put(cX, oy + 1, eTxt, (self.stats.err > 0) and errCol or dim, barbg, #eTxt)
        nitro.put(cX + #eTxt + 1, oy + 1, wTxt, (self.stats.warn > 0) and warn or dim, barbg, #wTxt)
        nitro.put(cX + #eTxt + #wTxt + 2, oy + 1, oTxt, (self.stats.ok > 0) and okCol or dim, barbg, #oTxt)
      end
    else
      local dica = (self.modo == "arquivo")
        and " Somente leitura: /Download/... ou /apps/..."
        or  " Cole (Ctrl+V) ou digite um trecho Lua 5.2 abaixo"
      nitro.put(ox + 1, oy + 1, dica, dim, barbg, w - 16)
      local badge = "OPENCOMPUTERS"
      nitro.put(ox + w - #badge - 2, oy + 1, badge, accent, barbg, #badge)
    end

    -- =====================================================================
    -- AREA PRINCIPAL (LINHAS 2 ate h - 5)
    -- =====================================================================
    local topY = oy + 2
    local area = math.max(4, h - 6)
    local visiveis = obterVisiveis(self)
    local total = #visiveis
    local maxRol = math.max(0, total - area)
    if self.rolagem > maxRol then self.rolagem = maxRol end

    if #self.saida == 0 then
      -- TELA INICIAL EM CARDS (VISUAL DE APP REAL)
      local cardW = w - 4
      if area >= 5 then
        nitro.rect(ox + 2, topY + 1, cardW, 4, panel)
        nitro.rect(ox + 2, topY + 1, 1, 4, accent)
        nitro.put(ox + 4, topY + 1, "LUA FIXER STUDIO", accent, panel, cardW - 4)
        nitro.put(ox + 4, topY + 2, "Auditoria local e assistida por IA para scripts Lua 5.2", text, panel, cardW - 4)
        nitro.put(ox + 4, topY + 3, "Detecta APIs proibidas, erros de sintaxe, nil e memoria", dim, panel, cardW - 4)
      end

      if area >= 14 then
        local colW = math.floor((cardW - 2) / 2)
        local leftX = ox + 2
        local rightX = leftX + colW + 2
        local cardY = topY + 6
        local cardH = 7

        -- Card Esquerdo: Recursos
        nitro.rect(leftX, cardY, colW, cardH, barbg)
        nitro.rect(leftX, cardY, colW, 1, panel)
        nitro.put(leftX + 1, cardY, "ANALISE INTELIGENTE", accent, panel, colW - 2)
        nitro.put(leftX + 1, cardY + 2, "+ Pre-check instantaneo", okCol, barbg, colW - 2)
        nitro.put(leftX + 3, cardY + 3, "APIs proibidas e blocos", dim, barbg, colW - 4)
        nitro.put(leftX + 1, cardY + 4, "+ Revisao por trechos", okCol, barbg, colW - 2)
        nitro.put(leftX + 3, cardY + 5, "Linhas reais e memoria", dim, barbg, colW - 4)

        -- Card Direito: Comandos
        nitro.rect(rightX, cardY, colW, cardH, barbg)
        nitro.rect(rightX, cardY, colW, 1, panel)
        nitro.put(rightX + 1, cardY, "ATALHOS RAPIDOS", accent, panel, colW - 2)
        nitro.put(rightX + 1, cardY + 2, "F1  Alternar Colar / Arq", text, barbg, colW - 2)
        nitro.put(rightX + 1, cardY + 3, "F2  Limpar resultados", text, barbg, colW - 2)
        nitro.put(rightX + 1, cardY + 4, "F3  Carregar exemplo Lua", text, barbg, colW - 2)
        nitro.put(rightX + 1, cardY + 5, "F4  Filtrar Erros/Avisos", text, barbg, colW - 2)
      end

      if area >= 16 then
        local tipY = topY + 14
        nitro.rect(ox + 2, tipY, cardW, 1, panel)
        desenharPill(nitro, ox + 2, tipY, " DICA ", bg, okCol)
        nitro.put(ox + 9, tipY, "Pressione F3 e depois Enter para testar agora.", text, panel, cardW - 8)
      end
    elseif total == 0 then
      -- Filtro ativo sem itens correspondentes
      local midY = topY + math.floor(area / 2)
      nitro.rect(ox + 4, midY - 1, w - 8, 3, panel)
      nitro.put(ox + 6, midY, "Nenhum item para o filtro [" .. (FILTRO_ROTULO[self.filtro] or "") .. "]. Aperte F4.", dim, panel, w - 12)
    else
      -- FEED DE DIAGNOSTICO COM GUTTER COLORIDO
      local fim = total - self.rolagem
      local ini = math.max(1, fim - area + 1)

      for row = 0, area - 1 do
        local idx = ini + row
        local y = topY + row
        if idx <= fim then
          local l = visiveis[idx]
          local corItem = mapaCor[l.c] or text

          if l.kind == "head" then
            nitro.rect(ox + 1, y, w - 4, 1, barbg)
            nitro.rect(ox + 1, y, 1, 1, accent)
            nitro.put(ox + 3, y, truncar(l.t, w - 7), accent, barbg, w - 7)
          elseif l.kind == "sub" then
            local tit = "-- " .. l.t .. " "
            local resto = math.max(0, (w - 4) - #tit)
            nitro.put(ox + 1, y, tit .. string.rep("-", resto), corItem, bg, w - 4)
          else
            -- Gutter esquerdo: selo (ERR/WRN/OK ) + separador vertical
            local tagTxt = l.tag or "   "
            if tagTxt ~= "   " then
              nitro.put(ox + 1, y, tagTxt, bg, corItem, 3)
            else
              nitro.put(ox + 1, y, "   ", dim, bg, 3)
            end
            nitro.put(ox + 4, y, "|", dim, bg, 1)
            nitro.put(ox + 6, y, l.t, corItem, bg, w - 9)
          end
        end
      end

      -- Barra de rolagem vertical estilizada na direita
      local barX = ox + w - 2
      if total > area then
        local trilhaH = math.max(1, area - 2)
        local thumbTam = math.max(1, math.floor((area / total) * trilhaH + 0.5))
        local posRatio = (maxRol > 0) and (1 - (self.rolagem / maxRol)) or 1
        local thumbIni = math.floor(posRatio * (trilhaH - thumbTam) + 0.5)

        nitro.put(barX, topY, "^", (self.rolagem < maxRol) and accent or dim, bg, 1)
        for row = 0, trilhaH - 1 do
          local ativo = (row >= thumbIni and row < thumbIni + thumbTam)
          nitro.put(barX, topY + 1 + row, ativo and "#" or ":", ativo and accent or dim, bg, 1)
        end
        nitro.put(barX, topY + area - 1, "v", (self.rolagem > 0) and accent or dim, bg, 1)
      else
        for row = 0, area - 1 do
          nitro.put(barX, topY + row, ".", panel, bg, 1)
        end
      end
    end

    -- =====================================================================
    -- LINHA h - 4: BARRA DE PROGRESSO (se ocupado) OU CABECALHO DA ENTRADA
    -- =====================================================================
    local sepY = oy + h - 4
    if self.progresso and self.progresso.total > 0 then
      local p = self.progresso
      local pct = math.floor((p.atual / p.total) * 100 + 0.5)
      local barW = math.max(8, w - 26)
      local cheio = math.floor((p.atual / p.total) * barW + 0.5)
      cheio = math.max(0, math.min(barW, cheio))
      local barra = "[" .. string.rep("#", cheio) .. string.rep(".", barW - cheio) .. "]"
      local info = string.format(" %3d%% %s", pct, truncar(p.label, 16))
      nitro.put(ox + 1, sepY, barra, accent, bg, #barra)
      nitro.put(ox + 1 + #barra, sepY, info, dim, bg, w - #barra - 2)
    else
      local limite = (self.modo == "arquivo") and MAX_CAMINHO or MAX_ENTRADA
      local tit = (self.modo == "arquivo") and " CAMINHO DO ARQUIVO " or " CODIGO LUA "
      local cont
      if self.modo == "colar" and #self.entrada > 0 then
        cont = string.format(" %dL | %d/%d ", contarLinhas(self.entrada), #self.entrada, limite)
      else
        cont = string.format(" %d/%d ", #self.entrada, limite)
      end
      local meio = math.max(0, w - 2 - #tit - #cont)
      nitro.put(ox + 1, sepY, tit, accent, bg, #tit)
      nitro.put(ox + 1 + #tit, sepY, string.rep("-", meio), dim, bg, meio)
      nitro.put(ox + w - #cont - 1, sepY, cont, dim, bg, #cont)
    end

    -- =====================================================================
    -- LINHA h - 3: CAIXA DE ENTRADA ESTILIZADA COM BOTAO [ENTER]
    -- =====================================================================
    local inpY = oy + h - 3
    nitro.rect(ox + 1, inpY, w - 2, 1, barbg)

    local tagInp = (self.modo == "arquivo") and " ARQ> " or " LUA> "
    desenharPill(nitro, ox + 1, inpY, tagInp, bg, accent)

    local btnEnter = " ENTER "
    local btnX = ox + w - #btnEnter - 1
    local btnBg = (#self.entrada > 0 and not self.ocupado) and okCol or panel
    local btnFg = (#self.entrada > 0 and not self.ocupado) and bg or dim
    desenharPill(nitro, btnX, inpY, btnEnter, btnFg, btnBg)

    local campoX = ox + 1 + #tagInp + 1
    local maxVis = math.max(1, btnX - campoX - 2)
    local vis = self.entrada:gsub("\n", " ; ")
    if #vis > maxVis then
      vis = "..." .. vis:sub(#vis - maxVis + 4)
    end

    if #vis == 0 then
      local placeholder = (self.modo == "arquivo")
        and "/apps/meu_script.lua"
        or  "Digite, cole (Ctrl+V) ou aperte F3..."
      nitro.put(campoX, inpY, truncar(placeholder, maxVis), dim, barbg, maxVis)
    else
      nitro.put(campoX, inpY, vis, text, barbg, maxVis)
      local cursorX = math.min(btnX - 2, campoX + #vis)
      nitro.put(cursorX, inpY, "_", accent, barbg, 1)
    end

    -- =====================================================================
    -- LINHA h - 2: BARRA DE NOTIFICACAO / STATUS
    -- =====================================================================
    local msgY = oy + h - 2
    local mCorKey = self.msgCor or "dim"
    local mCor = mapaCor[mCorKey] or dim
    local icone = "[i]"
    if mCorKey == "err" then icone = "[X]"
    elseif mCorKey == "warn" then icone = "[!]"
    elseif mCorKey == "ok" then icone = "[+]"
    end
    nitro.put(ox + 1, msgY, icone, mCor, bg, 3)
    nitro.put(ox + 5, msgY, truncar(self.msg or "", w - 7), mCor, bg, w - 7)

    -- =====================================================================
    -- LINHA h - 1: RODAPE COM TECLAS ESTILIZADAS (KEYCAPS)
    -- =====================================================================
    local footY = oy + h - 1
    nitro.rect(ox, footY, w, 1, panel)
    local kx = ox + 1
    local maxX = ox + w - 1
    kx = desenharTecla(nitro, kx, footY, "F1", "Modo", bg, accent, text, panel, maxX)
    kx = desenharTecla(nitro, kx, footY, "F2", "Limpa", text, barbg, dim, panel, maxX)
    kx = desenharTecla(nitro, kx, footY, "F3", "Ex", text, barbg, dim, panel, maxX)
    kx = desenharTecla(nitro, kx, footY, "F4", "Filtro", text, barbg, dim, panel, maxX)
    kx = desenharTecla(nitro, kx, footY, "Pg", "Rola", text, barbg, dim, panel, maxX)
    desenharTecla(nitro, kx, footY, "Esc", "Sai", bg, warn, dim, panel, maxX)
  end,

  onKey = function(self, char, code, nitro)
    if self.entrada == nil then self.entrada = "" end
    if code == 1 then return false end -- Esc

    if code == 59 then                       -- F1: troca o modo
      self.modo = (self.modo == "arquivo") and "colar" or "arquivo"
      self.entrada = ""
      self.msg, self.msgCor = "Modo alterado para " .. self.modo:upper() .. ".", "accent"
      return true
    elseif code == 60 then                   -- F2: limpa tudo
      self.saida = {}
      self.rolagem = 0
      self.entrada = ""
      self.filtro = "todos"
      self.stats = nil
      self.ultimoOrigem = nil
      self.msg, self.msgCor = "Sessao limpa.", "dim"
      return true
    elseif code == 61 then                   -- F3: carrega exemplo
      if not self.ocupado then
        self.modo = "colar"
        self.entrada = EXEMPLO_LUA
        self.msg, self.msgCor = "Exemplo carregado (5 linhas). Pressione Enter para analisar.", "ok"
      end
      return true
    elseif code == 62 then                   -- F4: alterna filtro (TODOS -> ERROS -> AVISOS+)
      local prox = 1
      for i, f in ipairs(FILTROS) do
        if f == self.filtro then
          prox = (i % #FILTROS) + 1
          break
        end
      end
      self.filtro = FILTROS[prox]
      self.rolagem = 0
      self.msg = "Filtro ativo: " .. (FILTRO_ROTULO[self.filtro] or "TODOS")
      self.msgCor = (self.filtro == "todos") and "dim" or "accent"
      return true
    elseif code == 200 then                  -- Seta cima
      self.rolagem = self.rolagem + 1
      return true
    elseif code == 208 then                  -- Seta baixo
      self.rolagem = math.max(0, self.rolagem - 1)
      return true
    elseif code == 201 then                  -- PageUp
      self.rolagem = self.rolagem + 8
      return true
    elseif code == 209 then                  -- PageDown
      self.rolagem = math.max(0, self.rolagem - 8)
      return true
    elseif code == 199 then                  -- Home (topo)
      self.rolagem = #obterVisiveis(self)
      return true
    elseif code == 207 then                  -- End (base)
      self.rolagem = 0
      return true
    elseif code == 28 or char == 13 then     -- Enter
      if self.ocupado then return true end
      if self.modo == "arquivo" then
        local caminho = self.entrada:match("^%s*(.-)%s*$")
        local codigo, erro = lerArquivo(nitro, caminho)
        if not codigo then
          self.msg, self.msgCor = erro, "err"
        else
          analisar(self, nitro, codigo, caminho)
        end
      else
        analisar(self, nitro, self.entrada, "trecho colado")
      end
      return true
    elseif code == 14 or char == 8 then      -- Backspace
      if not self.ocupado then self.entrada = self.entrada:sub(1, -2) end
      return true
    elseif type(char) == "number" and char >= 32 and char <= 126 then
      local limite = (self.modo == "arquivo") and MAX_CAMINHO or MAX_ENTRADA
      if not self.ocupado and #self.entrada < limite then
        self.entrada = self.entrada .. string.char(char)
      end
      return true
    end
    return true
  end,

  onPaste = function(self, texto)
    if self.ocupado or type(texto) ~= "string" then return true end
    local limite = (self.modo == "arquivo") and MAX_CAMINHO or MAX_ENTRADA
    local atual = self.entrada or ""
    local espaco = limite - #atual
    if espaco <= 0 then return true end
    local limpo = texto:gsub("\r", ""):gsub("\t", "  ")
    if self.modo == "arquivo" then limpo = limpo:gsub("\n", "") end
    self.entrada = atual .. limpo:sub(1, espaco)
    self.msg = string.format("Colado: %dL (%s).", contarLinhas(self.entrada), formatarBytes(#self.entrada))
    self.msgCor = "ok"
    return true
  end,

  commands = {
    -- /lua analisa <caminho>: analisa um arquivo no terminal e devolve o resultado
    analisa = function(args, nitro)
      local caminho = (type(args) == "table" and table.concat(args, " ")) or tostring(args or "")
      caminho = caminho:match("^%s*(.-)%s*$")
      local codigo, erro = lerArquivo(nitro, caminho)
      if not codigo then return erro end
      if type(nitro) ~= "table" or type(nitro.ia) ~= "function" then
        return "API nitro.ia indisponivel"
      end

      local pedacos, totalLinhas = dividir(codigo)
      local avisos = preVerificar(codigo)
      local saida = {
        string.format("== %s (%d linhas, %s, %d parte(s)) ==",
          caminho, totalLinhas, formatarBytes(#codigo), #pedacos)
      }
      if #avisos > 0 then
        for _, a in ipairs(avisos) do
          table.insert(saida, "[Pre-check] " .. a.msg)
        end
      end

      for i, p in ipairs(pedacos) do
        local prompt = INSTRUCAO .. string.format("[Linhas %d-%d]\n", p.ini, p.fim) .. p.texto
        if #prompt > MAX_PROMPT then prompt = prompt:sub(1, MAX_PROMPT) end
        local resp, err = nitro.ia(prompt)
        table.insert(saida, string.format("Parte %d/%d (L%d-L%d):\n%s",
          i, #pedacos, p.ini, p.fim, resp or ("erro - " .. tostring(err))))
        if not resp then break end
      end
      return table.concat(saida, "\n")
    end,
  },
}
