-- name: PainelSenhas
-- desc: Painel de chamadas da fila (le /Download/fila e atualiza sozinho)
-- ver: 1.0
-- LIMITES:
-- - Le /Download/fila/atual.txt e fila.txt. Nao grava nada.
-- - O alerta e visual: a tela pisca quando uma chamada nova chega (sem som).
-- - Atualiza a cada segundo enquanto estiver aberto.

local DIR = "/Download/fila"
local FILA = DIR .. "/fila.txt"
local ATUAL = DIR .. "/atual.txt"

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

local function lerLinhas(nitro, caminho)
  local t = nitro.readFile(caminho)
  local out = {}
  if type(t) == "string" then
    for l in t:gmatch("[^\n]+") do out[#out + 1] = l end
  end
  return out
end

local function corRisco(c, risco)
  if risco == "vermelho" then return c.err, "EMERGENCIA" end
  if risco == "amarelo" then return c.warn, "PRIORITARIO" end
  return c.ok, "NORMAL"
end

-- Desenha o texto grande: cada pixel '#' vira um bloco de 2x1
local function desenharGrande(nitro, x0, y0, texto, cor, bg)
  local x = x0
  for i = 1, #texto do
    local ch = texto:sub(i, i)
    local glifo = FONT[ch]
    if glifo then
      for row = 1, 5 do
        local linha = glifo[row]
        for col = 1, 3 do
          if linha:sub(col, col) == "#" then
            nitro.rect(x + (col - 1) * 2, y0 + row - 1, 2, 1, cor)
          end
        end
      end
      x = x + 8
    end
  end
  return x
end

return {
  title = "PainelSenhas",
  w = 56,
  h = 18,
  live = true,

  body = function(self, nitro)
    local c = nitro.colors
    local w, h = self.w, self.h
    local bgBase = c.bg

    -- a cada chamada nova (seq diferente), pisca a tela por alguns quadros
    local atual = lerLinhas(nitro, ATUAL)[1]
    local id, risco, guiche, seq = nil, nil, nil, nil
    if atual then
      id, risco, guiche, seq = atual:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    end
    if seq and seq ~= self.ultimoSeq then
      self.ultimoSeq = seq
      self.piscar = 6
    end

    local fundo = bgBase
    if self.piscar and self.piscar > 0 then
      self.piscar = self.piscar - 1
      if self.piscar % 2 == 0 then fundo = c.panel end
    end
    nitro.rect(1, 1, w, h, fundo)

    nitro.put(2, 1, "PAINEL DE SENHAS", c.accent, fundo, w - 4)

    if id then
      local cor, rotulo = corRisco(c, risco)
      local largura = #id * 8
      local x0 = math.max(2, math.floor((w - largura) / 2) + 1)
      desenharGrande(nitro, x0, 3, id, cor, fundo)
      local info = rotulo .. "   GUICHE " .. (guiche or "-")
      nitro.put(math.max(2, math.floor((w - #info) / 2) + 1), 9, info, cor, fundo, w - 4)
    else
      nitro.put(4, 5, "Aguardando a primeira chamada...", c.dim, fundo, w - 8)
    end

    -- historico das ultimas 5 chamadas (mais recente primeiro)
    local chamadas = {}
    for _, l in ipairs(lerLinhas(nitro, FILA)) do
      local i2, r2, s2, g2, q2 = l:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
      if i2 and s2 == "chamada" then
        chamadas[#chamadas + 1] = { id = i2, guiche = g2, seq = tonumber(q2) or 0 }
      end
    end
    table.sort(chamadas, function(a, b) return a.seq > b.seq end)

    nitro.put(2, 11, "Ultimas chamadas:", c.accent, fundo, w - 4)
    for i = 1, 5 do
      local item = chamadas[i]
      if item then
        nitro.put(4, 11 + i, item.id .. "   guiche " .. item.guiche, c.text, fundo, w - 8)
      end
    end

    -- contagem dos que estao esperando
    local esperando = 0
    for _, l in ipairs(lerLinhas(nitro, FILA)) do
      if l:match("|espera|") then esperando = esperando + 1 end
    end
    nitro.put(2, h, "Aguardando: " .. esperando, c.dim, fundo, w - 4)
  end,

  onKey = function(self, char, code, nitro)
    -- Esc fecha o painel
    if code == 1 then return false end
    return true
  end,
}
