-- name: PainelSenhas
-- desc: Painel de atendimento em tela cheia (recebe as chamadas pela rede)
-- ver: 3.2
-- LIMITES:
-- - Abre a porta 5020 (com permissao) e so aceita mensagens dela.
-- - Mostra as chamadas recebidas. Nao grava nada.
-- - Alerta visual (pisca o cabecalho). Sem som.
-- - Janela 60x20. Se a tela for menor, o sistema corta a janela.

local PORTA = 5020
local W, H = 60, 20

-- Fonte 3x5 para as letras e numeros das senhas
local FONT = {
  ["0"] = { "###", "# #", "# #", "# #", "###" },
  ["1"] = { " # ", "## ", " # ", " # ", "###" },
  ["2"] = { "###", "  #", "###", "#  ", "###" },
  ["3"] = { "###", "  #", "###", "  #", "###" },
  ["4"] = { "# #", "# #", "###", "  #", "  #" },
  ["5"] = { "###", "#  ", "###", "  #", "###" },
  ["6"] = { "###", "#  ", "###", "# #", "###" },
  ["7"] = { "###", "  #", "  #", "  #", "  #" },
  ["8"] = { "###", "# #", "###", "# #", "###" },
  ["9"] = { "###", "# #", "###", "  #", "###" },
  ["E"] = { "###", "#  ", "###", "#  ", "###" },
  ["U"] = { "# #", "# #", "# #", "# #", "###" },
  ["N"] = { "# #", "###", "###", "# #", "# #" },
  ["-"] = { "   ", "   ", "###", "   ", "   " },
}

-- Risco -> cor, nome do setor e rotulo
local RISCO = {
  vermelho = { label = "EMERGENCIA", setor = "Emergencia" },
  amarelo = { label = "PRIORITARIO", setor = "Prioritario" },
  verde = { label = "NORMAL", setor = "Normal" },
}

local function corRisco(c, risco)
  if risco == "vermelho" then return c.err end
  if risco == "amarelo" then return c.warn end
  return c.ok
end

-- Texto grande: cada pixel vira um bloco 2x1; caractere ocupa 7 colunas (com espaco)
local function desenharGrande(nitro, x0, y0, texto, cor)
  local x = x0
  for i = 1, #texto do
    local glifo = FONT[texto:sub(i, i)]
    if glifo then
      for row = 1, 5 do
        local linha = glifo[row]
        for col = 1, 3 do
          if linha:sub(col, col) == "#" then
            nitro.rect(x + (col - 1) * 2, y0 + row - 1, 2, 1, cor)
          end
        end
      end
      x = x + 7
    end
  end
  return x
end

-- Rede: placa sem fio se existir, senao com fio
local function rede(nitro)
  if type(nitro.net) == "table" and type(nitro.net.card) == "function" and nitro.net.card() then
    return nitro.net, "sem fio"
  end
  if type(nitro.wired) == "table" and type(nitro.wired.card) == "function" and nitro.wired.card() then
    return nitro.wired, "com fio"
  end
  return nil, nil
end

return {
  title = "PainelSenhas",
  w = W,
  h = H,
  live = true,

  body = function(self, nitro)
    local c = nitro.colors
    local w, h = self.w or W, self.h or H
    -- nitro.put/rect usam coordenadas da TELA: soma a posicao da janela
    local ox, oy = self.x, self.y
    local fundo = c.bg

    if not self.iniciado then
      self.iniciado = true
      self.hist = self.hist or {}
      self.piscar = self.piscar or 0
      local rd, tipo = rede(nitro)
      if type(nitro.net) == "table" and type(nitro.net.id) == "function" then
        self.meuId = tostring(nitro.net.id() or "")
      elseif type(nitro.wired) == "table" and type(nitro.wired.card) == "function" then
        local okC, cw = pcall(nitro.wired.card)
        if okC and type(cw) == "table" and cw.address then self.meuId = tostring(cw.address) end
      end
      if rd and rd.door then
        self.estadoRede = rd.door(PORTA) and (tipo .. ", porta " .. PORTA) or "porta recusada"
      else
        self.estadoRede = "sem placa de rede"
      end
    end

    -- cabecalho pisca quando chega chamada nova
    local corCab = c.panel
    if (self.piscar or 0) > 0 then
      self.piscar = self.piscar - 1
      if self.piscar % 2 == 0 then corCab = c.accent end
    end

    nitro.rect(ox, oy, w, h, fundo)

    -- cabecalho (linha 1)
    nitro.rect(ox, oy, w, 1, corCab)
    nitro.put(ox + 1, oy, "PAINEL DE ATENDIMENTO", c.text, corCab, 26)
    nitro.put(ox + 28, oy, "Rede: " .. tostring(self.estadoRede), c.dim, corCab, w - 29)

    -- ultima senha chamada (linhas 3-9)
    nitro.rect(ox + 1, oy + 2, w - 2, 7, c.panel)
    nitro.put(ox + 3, oy + 2, "ULTIMA SENHA CHAMADA", c.accent, c.panel, w - 6)
    local a = self.atual
    if a then
      local cor = corRisco(c, a.risco)
      local largura = #a.id * 7 - 1
      local x0 = ox + math.max(2, math.floor((w - largura) / 2) + 1)
      desenharGrande(nitro, x0, oy + 3, a.id, cor)
      local info = (RISCO[a.risco] and RISCO[a.risco].label or "NORMAL") .. "   GUICHE " .. a.guiche
      nitro.put(ox + math.max(2, math.floor((w - #info) / 2) + 1), oy + 8, info, cor, c.panel, w - 4)
    else
      nitro.put(ox + 3, oy + 5, "Aguardando a primeira chamada...", c.dim, c.panel, w - 6)
    end

    -- legenda de triagem (linha 10)
    nitro.rect(ox + 1, oy + 9, w - 2, 1, c.panel)
    nitro.rect(ox + 2, oy + 9, 1, 1, c.err)
    nitro.put(ox + 4, oy + 9, "Emergencia", c.text, c.panel, 12)
    nitro.rect(ox + 17, oy + 9, 1, 1, c.warn)
    nitro.put(ox + 19, oy + 9, "Prioritario", c.text, c.panel, 12)
    nitro.rect(ox + 33, oy + 9, 1, 1, c.ok)
    nitro.put(ox + 35, oy + 9, "Normal", c.text, c.panel, 10)

    -- tabela das ultimas chamadas (linhas 11-16)
    nitro.rect(ox + 1, oy + 10, w - 2, 7, c.panel)
    nitro.rect(ox + 1, oy + 10, w - 2, 1, c.accent)
    nitro.put(ox + 2, oy + 10, "SENHA", c.bg, c.accent, 7)
    nitro.put(ox + 10, oy + 10, "SETOR", c.bg, c.accent, 14)
    nitro.put(ox + 27, oy + 10, "GUICHE", c.bg, c.accent, 8)
    nitro.put(ox + 38, oy + 10, "STATUS", c.bg, c.accent, 10)
    for i = 1, 5 do
      local it = self.hist and self.hist[i]
      local y = oy + 10 + i
      if it then
        local cor = corRisco(c, it.risco)
        nitro.put(ox + 2, y, it.id, cor, c.panel, 7)
        nitro.put(ox + 10, y, (RISCO[it.risco] and RISCO[it.risco].setor) or "Normal", c.text, c.panel, 16)
        nitro.put(ox + 27, y, it.guiche, c.text, c.panel, 8)
        nitro.put(ox + 38, y, "CHAMADO", c.text, c.panel, 12)
      end
    end

    -- ID deste painel (linha 18): o operador copia isso para /guiche painel
    nitro.put(ox + 1, oy + h - 2, "ID deste painel: " .. tostring(self.meuId or "-"), c.accent, fundo, w - 2)

    -- rodape com aviso (ultima linha)
    nitro.rect(ox, oy + h - 1, w, 1, c.accent)
    nitro.put(ox + 1, oy + h - 1, "AGUARDE SUA SENHA SER CHAMADA. APRESENTE DOCUMENTO COM FOTO.", c.bg, c.accent, w - 2)
  end,

  -- chegam so as mensagens da porta 5020 (o sistema ja filtra pelas portas abertas)
  onModem = function(self, addr, port, dist, msg, nitro)
    if port ~= PORTA or type(msg) ~= "string" then return end
    self.hist = self.hist or {}
    local p = {}
    for campo in (msg .. "|"):gmatch("([^|]*)|") do p[#p + 1] = campo end

    if p[1] == "CHAMADA" and p[2] and p[5] then
      local seq = tonumber(p[5]) or 0
      if self.ultimoSeq == seq then return end
      self.ultimoSeq = seq
      self.atual = { id = p[2], risco = p[3], guiche = p[4] }
      table.insert(self.hist, 1, { id = p[2], risco = p[3], guiche = p[4] })
      while #self.hist > 5 do table.remove(self.hist) end
      self.piscar = 6
    elseif p[1] == "LIMPAR" then
      self.atual = nil
      self.hist = {}
      self.ultimoSeq = nil
      self.piscar = 0
    end
  end,

  onKey = function(self, char, code, nitro)
    if code == 1 then return false end
    return true
  end,
}
