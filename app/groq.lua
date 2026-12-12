-- name: Nitro Groq
-- desc: Assistente de IA (usa a IA local do Nitro OS)
-- ver: 1.0
-- LIMITES:
-- - Usa somente nitro.ia(prompt). Nao grava nada em disco.
-- - Prompt ate 1000 caracteres. Resposta ate 8 KB. Espera maxima 15 s.
-- - Um pedido por vez. A conversa some ao fechar a janela.

local MAX_PROMPT = 1000
local MAX_HIST = 40

-- Quebra o texto em linhas de no maximo "largura" caracteres
local function quebrar(texto, largura)
  if largura < 10 then largura = 10 end
  local linhas = {}
  for trecho in (tostring(texto or "") .. "\n"):gmatch("([^\n]*)\n") do
    while #trecho > largura do
      local corte = largura
      for i = largura, 1, -1 do
        if trecho:sub(i, i) == " " then corte = i - 1; break end
      end
      if corte < 1 then corte = largura end
      linhas[#linhas + 1] = trecho:sub(1, corte)
      trecho = trecho:sub(corte + 1):gsub("^%s+", "")
    end
    linhas[#linhas + 1] = trecho
  end
  return linhas
end

local function addHist(self, autor, texto)
  self.historico[#self.historico + 1] = { autor = autor, texto = texto }
  while #self.historico > MAX_HIST do table.remove(self.historico, 1) end
end

-- Tudo que depende de nitro passa por aqui: evita o erro "index a nil value"
local function apiOk(nitro)
  return type(nitro) == "table" and type(nitro.ia) == "function"
end

-- Envia uma pergunta. So e chamada a partir de onKey ou do comando.
local function perguntar(self, nitro, texto)
  if not apiOk(nitro) then
    self.msg, self.msgCor = "API nitro.ia indisponivel", "err"
    return
  end
  if self.ocupado then
    self.msg, self.msgCor = "Aguarde a resposta anterior.", "warn"
    return
  end
  if texto == "" then return end
  if #texto > MAX_PROMPT then
    self.msg, self.msgCor = "Prompt grande demais (max 1000).", "warn"
    return
  end
  addHist(self, "voce", texto)
  self.ocupado = true
  self.msg, self.msgCor = "Pensando...", "dim"
  local resposta, erro = nitro.ia(texto)
  self.ocupado = false
  if resposta then
    addHist(self, "ia", resposta)
    self.msg, self.msgCor = "Pronto.", "ok"
  else
    addHist(self, "info", "Erro: " .. tostring(erro or "falha"))
    self.msg, self.msgCor = tostring(erro or "falha"), "err"
  end
  self.rolagem = 0
end

return {
  title = "Nitro Groq",
  w = 60,
  h = 20,

  body = function(self, nitro)
    if not self.historico then
      self.historico, self.entrada, self.ocupado = {}, "", false
      self.rolagem, self.msg, self.msgCor = 0, "Digite uma pergunta e aperte Enter.", "dim"
    end
    local c = nitro.colors
    local w, h = self.w, self.h
    -- nitro.put/rect usam coordenadas da TELA: soma a posicao da janela
    local ox, oy = self.x, self.y

    nitro.rect(ox, oy, w, h, c.bg)
    nitro.rect(ox, oy, w, 1, c.panel)
    nitro.put(ox + 2, oy, "NITRO GROQ", c.accent, c.panel, 12)
    if self.ocupado then
      nitro.put(ox + w - 13, oy, "Pensando...", c.warn, c.panel, 12)
    end

    -- Historico (linhas 3 ate h-4)
    local linhas = {}
    for _, item in ipairs(self.historico) do
      local cor, prefixo = c.dim, "[i] "
      if item.autor == "voce" then cor, prefixo = c.ok, "Voce: "
      elseif item.autor == "ia" then cor, prefixo = c.text, "IA: " end
      for _, l in ipairs(quebrar(prefixo .. item.texto, w - 4)) do
        linhas[#linhas + 1] = { t = l, cor = cor }
      end
      linhas[#linhas + 1] = { t = "", cor = c.bg }
    end
    local alt = h - 6
    local maxRol = math.max(0, #linhas - alt)
    if self.rolagem > maxRol then self.rolagem = maxRol end
    local fim = #linhas - self.rolagem
    local ini = math.max(1, fim - alt + 1)
    for i = ini, fim do
      local l = linhas[i]
      nitro.put(ox + 2, oy + 2 + (i - ini), l.t, l.cor, c.bg, w - 4)
    end

    -- Entrada (linha h-2) e status (h-1)
    nitro.rect(ox, oy + h - 3, w, 1, c.barbg)
    local vis = self.entrada
    if #vis > w - 6 then vis = vis:sub(#vis - (w - 6) + 1) end
    nitro.put(ox + 2, oy + h - 3, "> " .. vis .. "_", c.text, c.barbg, w - 4)
    nitro.put(ox + 2, oy + h - 2, self.msg or "", c[self.msgCor or "dim"] or c.dim, c.bg, w - 4)
    nitro.put(ox + 2, oy + h - 1, "Enter envia | Setas rolam | Esc fecha", c.dim, c.bg, w - 4)
  end,

  onKey = function(self, char, code, nitro)
    if not self.historico then self.historico, self.entrada, self.ocupado = {}, "", false self.rolagem = 0 end
    if code == 1 then return false end
    if code == 200 then self.rolagem = self.rolagem + 1; return true end
    if code == 208 then self.rolagem = math.max(0, self.rolagem - 1); return true end
    if code == 28 or char == 13 then
      local texto = (self.entrada:gsub("^%s+", ""):gsub("%s+$", ""))
      self.entrada = ""
      if texto == "/limpar" then
        self.historico, self.rolagem = {}, 0
        self.msg, self.msgCor = "Conversa limpa.", "ok"
      else
        perguntar(self, nitro, texto)
      end
      return true
    end
    if code == 14 or char == 8 then
      self.entrada = self.entrada:sub(1, -2)
      return true
    end
    if type(char) == "number" and char >= 32 and char <= 126 and #self.entrada < MAX_PROMPT then
      self.entrada = self.entrada .. string.char(char)
    end
    return true
  end,

  commands = {
    -- /nitro groq pergunta <texto>: responde no Terminal sem abrir a janela
    pergunta = function(args, nitro)
      local texto = type(args) == "table" and table.concat(args, " ") or tostring(args or "")
      texto = texto:gsub("^%s+", ""):gsub("%s+$", "")
      if texto == "" then return "prompt vazio" end
      if #texto > MAX_PROMPT then return "prompt grande demais (max 1000)" end
      if not apiOk(nitro) then return "API nitro.ia indisponivel" end
      local resposta, erro = nitro.ia(texto)
      return resposta or tostring(erro or "falha")
    end,
  },
}
