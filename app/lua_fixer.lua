-- name: Lua Fixer
-- desc: Analisa scripts Lua com a IA local (erros, nil, APIs proibidas, memoria)
-- ver: 1.0
-- LIMITES:
-- - Le arquivos so de /Download/ e /apps/. Nao grava nada.
-- - Usa nitro.ia(prompt): prompt maximo 1000 caracteres, por isso o codigo
--   e analisado em pedacos de ate 600 caracteres (um pedido de cada vez).
-- - Teclas: digite e Enter (modo Colar) ou caminho e Enter (modo Arquivo).
--   F1 troca o modo, F2 limpa, setas rolam a saida, Esc fecha.

local MAX_PROMPT = 1000
local TAM_TRECHO = 600
local MAX_SAIDA = 200
local LARGURA = 56

local INSTRUCAO = "Analise este trecho Lua 5.2 do OpenComputers. Ambiente restrito: " ..
  "sem require, io, os, component, computer, load, debug. Liste erros de sintaxe, " ..
  "variaveis nil, chamadas a funcoes inexistentes e uso excessivo de memoria. " ..
  "Formato: linha - problema - correcao. Seja curto. Trecho:\n"

-- Quebra o codigo em pedacos de ate TAM_TRECHO, sempre em quebras de linha
local function dividir(codigo)
  local pedacos, atual = {}, ""
  for linha in (codigo .. "\n"):gmatch("([^\n]*)\n") do
    while #linha > TAM_TRECHO do
      if atual ~= "" then table.insert(pedacos, atual); atual = "" end
      table.insert(pedacos, linha:sub(1, TAM_TRECHO))
      linha = linha:sub(TAM_TRECHO + 1)
    end
    if #atual + #linha + 1 > TAM_TRECHO and atual ~= "" then
      table.insert(pedacos, atual)
      atual = linha
    else
      atual = (atual == "") and linha or (atual .. "\n" .. linha)
    end
  end
  if atual ~= "" then table.insert(pedacos, atual) end
  return pedacos
end

-- Quebra uma resposta em linhas da largura da janela
local function quebrar(texto, largura)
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
  if type(p) ~= "string" or p == "" then return false end
  if p:find("%.%.", 1) then return false end
  return p:sub(1, 10) == "/Download/" or p:sub(1, 6) == "/apps/"
end

local function adicionarSaida(self, texto, cor)
  self.saida = self.saida or {}
  for _, l in ipairs(quebrar(texto, LARGURA)) do
    table.insert(self.saida, { t = l, c = cor })
  end
  while #self.saida > MAX_SAIDA do table.remove(self.saida, 1) end
  self.rolagem = 0
end

-- Analisa um codigo: manda cada pedaco para a IA e mostra a resposta
local function analisar(self, nitro, codigo, origem)
  if self.ocupado then
    self.msg, self.msgCor = "Aguarde a analise anterior.", "warn"
    return
  end
  if type(nitro) ~= "table" or type(nitro.ia) ~= "function" then
    self.msg, self.msgCor = "API nitro.ia indisponivel.", "err"
    return
  end
  if codigo == nil or codigo:match("^%s*$") then
    self.msg, self.msgCor = "Nada para analisar.", "warn"
    return
  end

  local pedacos = dividir(codigo)
  self.ocupado = true
  adicionarSaida(self, "== " .. origem .. " (" .. #pedacos .. " parte(s)) ==", "accent")

  for i, pedaco in ipairs(pedacos) do
    self.msg, self.msgCor = "Analisando parte " .. i .. " de " .. #pedacos .. "...", "dim"
    local prompt = INSTRUCAO .. pedaco
    if #prompt > MAX_PROMPT then prompt = prompt:sub(1, MAX_PROMPT) end
    local resposta, erro = nitro.ia(prompt)
    if resposta then
      adicionarSaida(self, "Parte " .. i .. ":", "text")
      adicionarSaida(self, resposta, "text")
    else
      adicionarSaida(self, "Parte " .. i .. " - erro: " .. tostring(erro or "falha"), "err")
      break
    end
  end

  self.ocupado = false
  self.msg, self.msgCor = "Analise concluida.", "ok"
end

-- Le um arquivo permitido
local function lerArquivo(nitro, caminho)
  if not caminhoValido(caminho) then
    return nil, "caminho permitido: /Download/... ou /apps/..."
  end
  if type(nitro) ~= "table" or type(nitro.readFile) ~= "function" then
    return nil, "API nitro.readFile indisponivel"
  end
  local ok, res = pcall(nitro.readFile, caminho)
  if not ok or type(res) ~= "string" then
    return nil, "nao foi possivel ler o arquivo"
  end
  return res
end

return {
  title = "Lua Fixer",
  w = 60,
  h = 22,

  body = function(self, nitro)
    if self.entrada == nil then
      self.entrada = ""
      self.modo = "colar"          -- "colar" ou "arquivo"
      self.saida = {}
      self.rolagem = 0
      self.ocupado = false
      self.msg, self.msgCor = "Cole um trecho ou troque para Arquivo (F1).", "dim"
    end
    if type(nitro) ~= "table" or type(nitro.colors) ~= "table" then return end
    local c = nitro.colors
    local w, h = self.w, self.h
    local ox, oy = self.x, self.y

    nitro.rect(ox, oy, w, h, c.bg)
    nitro.rect(ox, oy, w, 1, c.panel)
    nitro.put(ox + 2, oy, "LUA FIXER", c.accent, c.panel, 12)
    local modo = (self.modo == "arquivo") and "[ARQUIVO]" or "[COLAR]"
    nitro.put(ox + w - #modo - 2, oy, modo, c.warn, c.panel, #modo)

    -- Saida (linhas 3 ate h-4)
    local area = (h - 3) - 3 + 1
    local total = #self.saida
    local maxRol = math.max(0, total - area)
    if self.rolagem > maxRol then self.rolagem = maxRol end
    local fim = total - self.rolagem
    local ini = math.max(1, fim - area + 1)
    local y = oy + 2
    for i = ini, fim do
      local l = self.saida[i]
      nitro.put(ox + 2, y, l.t, c[l.c] or c.text, c.bg, w - 4)
      y = y + 1
    end
    if total == 0 then
      nitro.put(ox + 2, oy + 3, "Cole um codigo Lua ou um caminho de arquivo.", c.dim, c.bg, w - 4)
    end

    -- Entrada (linha h-3)
    local rotulo = (self.modo == "arquivo") and "Caminho: " or "Codigo: "
    nitro.rect(ox + 1, oy + h - 3, w - 2, 1, c.barbg)
    local vis = self.entrada
    local maxVis = w - #rotulo - 6
    if #vis > maxVis then vis = vis:sub(#vis - maxVis + 1) end
    nitro.put(ox + 2, oy + h - 3, rotulo .. vis .. "_", c.text, c.barbg, w - 4)

    nitro.put(ox + 2, oy + h - 2, self.msg or "", c[self.msgCor or "dim"] or c.dim, c.bg, w - 4)
    nitro.put(ox + 2, oy + h - 1, "Enter analisa | F1 modo | F2 limpa | Setas rolam | Esc", c.dim, c.bg, w - 4)
  end,

  onKey = function(self, char, code, nitro)
    if self.entrada == nil then self.entrada = "" end
    if code == 1 then return false end

    if code == 59 then                       -- F1: troca o modo
      self.modo = (self.modo == "arquivo") and "colar" or "arquivo"
      self.entrada = ""
      return true
    elseif code == 60 then                   -- F2: limpa
      self.saida = {}
      self.rolagem = 0
      self.entrada = ""
      self.msg, self.msgCor = "Limpo.", "dim"
      return true
    elseif code == 200 then
      self.rolagem = self.rolagem + 1
      return true
    elseif code == 208 then
      self.rolagem = math.max(0, self.rolagem - 1)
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
      if not self.ocupado and #self.entrada < MAX_PROMPT then
        self.entrada = self.entrada .. string.char(char)
      end
      return true
    end
    return true
  end,

  onPaste = function(self, texto)
    if self.ocupado or type(texto) ~= "string" then return true end
    local limpo = texto:gsub("\r", ""):gsub("\t", "  ")
    self.entrada = (self.entrada or "") .. limpo:sub(1, MAX_PROMPT - #(self.entrada or ""))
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
      local saida = {}
      for i, pedaco in ipairs(dividir(codigo)) do
        local prompt = INSTRUCAO .. pedaco
        if #prompt > MAX_PROMPT then prompt = prompt:sub(1, MAX_PROMPT) end
        local resp, err = nitro.ia(prompt)
        table.insert(saida, "Parte " .. i .. ": " .. (resp or ("erro - " .. tostring(err))))
        if not resp then break end
      end
      return table.concat(saida, "\n")
    end,
  },
}
