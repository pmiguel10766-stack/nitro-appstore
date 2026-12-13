-- name: NetBench
-- desc: Testa endpoints (GitHub e IA local): status, tamanho, tempo e formato
-- ver: 1.0
-- LIMITES:
-- - So testa raw.githubusercontent.com, api.github.com e a IA local (nitro.ia).
--   Qualquer outro endereco e recusado pelo proprio sistema.
-- - Tempo so aparece se a API tiver nitro.uptime (mostra "n/d" se nao tiver).
-- - Teclas: 1 GitHub raw, 2 GitHub API, 3 IA local; ou digite uma URL https e Enter.
--   Esc fecha. Guarda so o historico da sessao, nada em disco.

local MAX_HIST = 10
local PRESETS = {
  { k = "1", nome = "GitHub raw", tipo = "web",
    url = "https://raw.githubusercontent.com/pmiguel10766-stack/Atualizar_Nitro_OS/main/files.txt" },
  { k = "2", nome = "GitHub API", tipo = "web",
    url = "https://api.github.com/repos/pmiguel10766-stack/Atualizar_Nitro_OS", json = true },
  { k = "3", nome = "IA local", tipo = "ia" },
}

-- Tempo em segundos, ou nil se a API nao tiver nitro.uptime
local function agora(nitro)
  if type(nitro) == "table" and type(nitro.uptime) == "function" then
    local ok, t = pcall(nitro.uptime)
    if ok and type(t) == "number" then return t end
  end
  return nil
end

-- Traduz o motivo de falha para uma frase curta
local function classificar(motivo)
  motivo = tostring(motivo or "falhou")
  if motivo:find("permitido", 1, true) then return "BLOQUEADO", "endereco nao permitido" end
  if motivo:find("Internet", 1, true) then return "SEM PLACA", "sem Internet Card" end
  if motivo:find("grande", 1, true) then return "GRANDE", "resposta maior que 64 KB" end
  if motivo:find("tempo", 1, true) then return "TIMEOUT", "tempo esgotado" end
  if motivo:find("ocupada", 1, true) then return "OCUPADO", "outro pedido em andamento" end
  return "ERRO", motivo
end

-- Executa um teste e devolve um registro para o historico
local function testar(nitro, alvo)
  local t0 = agora(nitro)
  local reg = { nome = alvo.nome, tam = 0, tempo = nil, estado = "", detalhe = "" }

  if alvo.tipo == "ia" then
    if type(nitro) ~= "table" or type(nitro.ia) ~= "function" then
      reg.estado, reg.detalhe = "ERRO", "API nitro.ia indisponivel"
    else
      local resp, erro = nitro.ia("Responda apenas: ok")
      if resp then
        reg.tam = #resp
        reg.estado = (#resp > 0) and "OK" or "VAZIO"
        reg.detalhe = resp:sub(1, 30)
      else
        reg.estado, reg.detalhe = classificar(erro)
      end
    end
  else
    if type(nitro) ~= "table" or type(nitro.web) ~= "function" then
      reg.estado, reg.detalhe = "ERRO", "API nitro.web indisponivel"
    else
      local corpo, erro = nitro.web(alvo.url)
      if corpo then
        reg.tam = #corpo
        if #corpo == 0 then
          reg.estado, reg.detalhe = "VAZIO", "resposta sem conteudo"
        elseif alvo.json and corpo:sub(1, 1) ~= "{" then
          reg.estado, reg.detalhe = "FORMATO", "esperado JSON, veio outro texto"
        else
          reg.estado, reg.detalhe = "OK", corpo:sub(1, 30):gsub("[\r\n]", " ")
        end
      else
        reg.estado, reg.detalhe = classificar(erro)
      end
    end
  end

  local t1 = agora(nitro)
  if t0 and t1 then reg.tempo = t1 - t0 end
  return reg
end

local function registrar(self, reg)
  self.hist = self.hist or {}
  table.insert(self.hist, 1, reg)
  while #self.hist > MAX_HIST do table.remove(self.hist) end
end

-- Aceita so https://, e so os hosts permitidos (a checagem final e do sistema)
local function alvoDeUrl(url)
  url = tostring(url or ""):match("^%s*(.-)%s*$")
  if url:sub(1, 8) ~= "https://" then return nil, "use https://" end
  local host = url:match("^https://([^/]+)/")
  if host ~= "raw.githubusercontent.com" and host ~= "api.github.com" then
    return nil, "so raw.githubusercontent.com e api.github.com"
  end
  return { nome = host, tipo = "web", url = url }
end

local function cor(c, estado)
  if estado == "OK" then return c.ok end
  if estado == "VAZIO" or estado == "FORMATO" or estado == "GRANDE" then return c.warn end
  return c.err
end

return {
  title = "NetBench",
  w = 60,
  h = 22,

  body = function(self, nitro)
    if self.entrada == nil then
      self.entrada = ""
      self.hist = {}
      self.msg, self.msgCor = "Teste um endpoint: 1, 2, 3 ou digite uma URL.", "dim"
    end
    if type(nitro) ~= "table" or type(nitro.colors) ~= "table" then return end
    local c = nitro.colors
    local w, h = self.w, self.h
    local ox, oy = self.x, self.y

    nitro.rect(ox, oy, w, h, c.bg)
    nitro.rect(ox, oy, w, 1, c.panel)
    nitro.put(ox + 2, oy, "NETBENCH", c.accent, c.panel, 10)
    local tempoOk = (type(nitro.uptime) == "function") and "tempo: ok" or "tempo: n/d"
    nitro.put(ox + w - #tempoOk - 2, oy, tempoOk, c.dim, c.panel, #tempoOk)

    -- Atalhos dos testes (linha 3)
    local x = ox + 2
    for _, p in ipairs(PRESETS) do
      local txt = " " .. p.k .. " " .. p.nome .. " "
      nitro.put(x, oy + 2, txt, c.bg, c.accent, #txt)
      x = x + #txt + 2
    end

    -- Cabecalho da tabela (linha 5)
    nitro.put(ox + 2, oy + 4, "TESTE", c.dim, c.bg, 12)
    nitro.put(ox + 15, oy + 4, "ESTADO", c.dim, c.bg, 10)
    nitro.put(ox + 27, oy + 4, "TEMPO", c.dim, c.bg, 8)
    nitro.put(ox + 36, oy + 4, "BYTES", c.dim, c.bg, 7)
    nitro.put(ox + 44, oy + 4, "DETALHE", c.dim, c.bg, w - 46)

    -- Historico (linhas 6 ate h-5)
    local y = oy + 5
    for i, r in ipairs(self.hist or {}) do
      if y > oy + h - 5 then break end
      local bg = (i % 2 == 1) and c.panel or c.bg
      nitro.rect(ox + 1, y, w - 2, 1, bg)
      nitro.put(ox + 2, y, r.nome, c.text, bg, 12)
      nitro.put(ox + 15, y, r.estado, cor(c, r.estado), bg, 10)
      nitro.put(ox + 27, y, r.tempo and string.format("%.2fs", r.tempo) or "n/d", c.text, bg, 8)
      nitro.put(ox + 36, y, tostring(r.tam), c.text, bg, 7)
      nitro.put(ox + 44, y, r.detalhe or "", c.dim, bg, w - 46)
      y = y + 1
    end
    if #(self.hist or {}) == 0 then
      nitro.put(ox + 2, oy + 6, "Nenhum teste ainda. Use 1, 2, 3 ou uma URL.", c.dim, c.bg, w - 4)
    end

    -- Entrada (linha h-3) e mensagem (linha h-2)
    nitro.rect(ox + 1, oy + h - 3, w - 2, 1, c.barbg)
    local vis = self.entrada
    if #vis > w - 12 then vis = vis:sub(#vis - (w - 12) + 1) end
    nitro.put(ox + 2, oy + h - 3, "URL: " .. vis .. "_", c.text, c.barbg, w - 4)
    nitro.put(ox + 2, oy + h - 2, self.msg or "", c[self.msgCor or "dim"] or c.dim, c.bg, w - 4)
    nitro.put(ox + 2, oy + h - 1, "Enter testa a URL | 1 2 3 testes rapidos | Esc fecha", c.dim, c.bg, w - 4)
  end,

  onKey = function(self, char, code, nitro)
    if self.entrada == nil then self.entrada = "" end
    if code == 1 then return false end

    if code == 28 or char == 13 then
      local texto = self.entrada:match("^%s*(.-)%s*$")
      if texto == "" then return true end
      local alvo, erro = alvoDeUrl(texto)
      if not alvo then
        self.msg, self.msgCor = erro, "warn"
        return true
      end
      self.msg, self.msgCor = "Testando...", "dim"
      registrar(self, testar(nitro, alvo))
      self.entrada = ""
      self.msg, self.msgCor = "Teste concluido.", "ok"
      return true
    elseif code == 14 or char == 8 then
      self.entrada = self.entrada:sub(1, -2)
      return true
    elseif type(char) == "number" and char >= 32 and char <= 126 then
      -- digitos 1, 2, 3 disparam os testes rapidos quando a caixa esta vazia
      if self.entrada == "" and (char == 49 or char == 50 or char == 51) then
        local p = PRESETS[char - 48]
        self.msg, self.msgCor = "Testando " .. p.nome .. "...", "dim"
        registrar(self, testar(nitro, p))
        self.msg, self.msgCor = "Teste concluido.", "ok"
        return true
      end
      if #self.entrada < 200 then
        self.entrada = self.entrada .. string.char(char)
      end
      return true
    end
    return true
  end,

  onPaste = function(self, texto)
    if type(texto) == "string" and (self.entrada or "") ~= nil then
      self.entrada = (self.entrada or "") .. texto:gsub("[\r\n]", ""):sub(1, 200 - #(self.entrada or ""))
    end
    return true
  end,

  commands = {
    -- /netbench 1|2|3|<url>: roda um teste no terminal
    testar = function(args, nitro)
      local arg = (type(args) == "table" and table.concat(args, " ")) or tostring(args or "")
      arg = arg:match("^%s*(.-)%s*$")
      local alvo
      if arg == "1" or arg == "2" or arg == "3" then
        alvo = PRESETS[tonumber(arg)]
      else
        local err
        alvo, err = alvoDeUrl(arg)
        if not alvo then return err end
      end
      local r = testar(nitro, alvo)
      local tempo = r.tempo and string.format("%.2fs", r.tempo) or "n/d"
      return r.estado .. " | tempo " .. tempo .. " | " .. r.tam .. " bytes | " .. (r.detalhe or "")
    end,
  },
}
