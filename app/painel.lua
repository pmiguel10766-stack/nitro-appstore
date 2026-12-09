-- name: PainelSenhas
-- desc: Painel de atendimento em tela cheia (recebe as chamadas pela rede)
-- ver: 4.1
-- LIMITES:
-- - Abre a porta 5020 (com permissao) e so aceita mensagens dela.
-- - Mostra as chamadas recebidas. Nao grava nada.
-- - Alerta visual (pisca o cabecalho). Sem som.
-- - Ajusta automaticamente ao tamanho maximo da tela.

local PORTA = 5020
local W, H = 160, 50

-- Paleta hospitalar
local PAL = {
  bg          = 0x0A1628,
  header      = 0x0F2942,
  headerFlash = 0x1D4E89,
  card        = 0x11243E,
  cardHead    = 0x1B4370,
  heroBg      = 0x14365D,
  rowA        = 0x132946,
  rowB        = 0x0E2038,
  rowHot      = 0x261F33,
  text        = 0xF8FAFC,
  sub         = 0x93C5FD,
  dim         = 0x94A3B8,
  gold        = 0xFFD166,
  ok          = 0x22C55E,
  warn        = 0xFACC15,
  orange      = 0xF97316,
  err         = 0xEF4444,
  info        = 0x3B82F6,
  footer      = 0x1B4370,
}

-- Fonte 3x5 completa (A-Z, 0-9, -, ., espaco)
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
  ["A"] = { " # ", "# #", "###", "# #", "# #" },
  ["B"] = { "## ", "# #", "## ", "# #", "## " },
  ["C"] = { "###", "#  ", "#  ", "#  ", "###" },
  ["D"] = { "## ", "# #", "# #", "# #", "## " },
  ["E"] = { "###", "#  ", "###", "#  ", "###" },
  ["F"] = { "###", "#  ", "###", "#  ", "#  " },
  ["G"] = { "###", "#  ", "# #", "# #", "###" },
  ["H"] = { "# #", "# #", "###", "# #", "# #" },
  ["I"] = { "###", " # ", " # ", " # ", "###" },
  ["J"] = { "  #", "  #", "  #", "# #", "###" },
  ["K"] = { "# #", "# #", "## ", "# #", "# #" },
  ["L"] = { "#  ", "#  ", "#  ", "#  ", "###" },
  ["M"] = { "# #", "###", "###", "# #", "# #" },
  ["N"] = { "# #", "###", "###", "# #", "# #" },
  ["O"] = { "###", "# #", "# #", "# #", "###" },
  ["P"] = { "###", "# #", "###", "#  ", "#  " },
  ["Q"] = { "###", "# #", "# #", "###", "  #" },
  ["R"] = { "###", "# #", "## ", "# #", "# #" },
  ["S"] = { "###", "#  ", "###", "  #", "###" },
  ["T"] = { "###", " # ", " # ", " # ", " # " },
  ["U"] = { "# #", "# #", "# #", "# #", "###" },
  ["V"] = { "# #", "# #", "# #", "# #", " # " },
  ["W"] = { "# #", "# #", "###", "###", "# #" },
  ["X"] = { "# #", "# #", " # ", "# #", "# #" },
  ["Y"] = { "# #", "# #", " # ", " # ", " # " },
  ["Z"] = { "###", "  #", " # ", "#  ", "###" },
  ["-"] = { "   ", "   ", "###", "   ", "   " },
  ["."] = { "   ", "   ", "   ", "   ", " # " },
  [" "] = { "   ", "   ", "   ", "   ", "   " },
}

-- Protocolo de Manchester / Triagem
local RISCO = {
  vermelho = { label = "EMERGENCIA",    setor = "Emergencia",    cor = PAL.err },
  laranja  = { label = "MUITO URGENTE", setor = "Muito Urgente", cor = PAL.orange },
  amarelo  = { label = "PRIORITARIO",   setor = "Prioritario",   cor = PAL.warn },
  verde    = { label = "NORMAL",        setor = "Normal",        cor = PAL.ok },
  azul     = { label = "NAO URGENTE",   setor = "Nao Urgente",   cor = PAL.info },
}

local function infoRisco(risco)
  local r = RISCO[tostring(risco or "verde"):lower()]
  return r or RISCO.verde
end

-- Texto grande: cada pixel vira bloco 2x1; cada caractere ocupa 7 colunas
local function desenharGrande(nitro, x0, y0, texto, cor, maxX)
  local s = tostring(texto or ""):upper()
  local x = x0
  for i = 1, #s do
    if maxX and (x + 5) > maxX then break end
    local glifo = FONT[s:sub(i, i)]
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

local function formatUptime(sec)
  local t = math.floor(tonumber(sec) or 0)
  local hh = math.floor(t / 3600) % 100
  local mm = math.floor((t % 3600) / 60)
  local ss = t % 60
  return string.format("%02d:%02d:%02d", hh, mm, ss)
end

-- Tenta abrir a porta 5020 uma unica vez por tentativa (sem loop de erro em body)
local function abrirPorta(self, nitro)
  self.tentouPorta = true
  self.portaAberta = false

  local temSemFio = type(nitro.net) == "table" and type(nitro.net.card) == "function" and nitro.net.card()
  local temComFio = type(nitro.wired) == "table" and type(nitro.wired.card) == "function" and nitro.wired.card()

  if temSemFio and type(nitro.net.door) == "function" then
    local pOk, ok = pcall(nitro.net.door, PORTA)
    if pOk and ok then
      self.portaAberta = true
      self.tipoRede = "Sem fio"
      self.estadoRede = "ONLINE  Porta " .. PORTA
      self.estadoCor = PAL.ok
      return
    end
  end

  if temComFio and type(nitro.wired.door) == "function" then
    local pOk, ok = pcall(nitro.wired.door, PORTA)
    if pOk and ok then
      self.portaAberta = true
      self.tipoRede = "Com fio"
      self.estadoRede = "ONLINE  Porta " .. PORTA
      self.estadoCor = PAL.ok
      return
    end
  end

  if not temSemFio and not temComFio then
    self.tipoRede = "Nenhuma"
    self.estadoRede = "SEM PLACA DE REDE"
    self.estadoCor = PAL.dim
  else
    self.tipoRede = temSemFio and "Sem fio" or "Com fio"
    self.estadoRede = "OFFLINE (F5)"
    self.estadoCor = PAL.warn
  end
end

local function desenharTabela(nitro, x, y, w, maxRows, hist)
  nitro.rect(x, y, w, maxRows + 1, PAL.card)
  nitro.rect(x, y, w, 1, PAL.cardHead)

  local colSenha  = x + 2
  local colSetor  = x + 11
  local colGuiche = x + math.max(24, w - 22)
  local colStatus = x + math.max(34, w - 11)

  nitro.put(colSenha,  y, "SENHA",  PAL.text, PAL.cardHead, 8)
  nitro.put(colSetor,  y, "SETOR",  PAL.text, PAL.cardHead, colGuiche - colSetor - 1)
  nitro.put(colGuiche, y, "GUICHE", PAL.text, PAL.cardHead, colStatus - colGuiche - 1)
  nitro.put(colStatus, y, "STATUS", PAL.text, PAL.cardHead, (x + w) - colStatus - 1)

  for i = 1, maxRows do
    local ry = y + i
    local it = hist and hist[i]
    local rowBg = (i % 2 == 1) and PAL.rowA or PAL.rowB
    if i == 1 and it then rowBg = PAL.rowHot end
    nitro.rect(x, ry, w, 1, rowBg)

    if it then
      local rInfo = infoRisco(it.risco)
      nitro.put(x, ry, "▌", rInfo.cor, rowBg, 1)
      nitro.put(colSenha,  ry, it.id, rInfo.cor, rowBg, 8)
      nitro.put(colSetor,  ry, rInfo.setor:upper(), PAL.text, rowBg, colGuiche - colSetor - 1)
      nitro.put(colGuiche, ry, it.guiche, PAL.sub, rowBg, colStatus - colGuiche - 1)
      local st = (i == 1) and "CHAMANDO" or "CHAMADO"
      local stCor = (i == 1) and PAL.gold or PAL.dim
      nitro.put(colStatus, ry, st, stCor, rowBg, (x + w) - colStatus - 1)
    elseif i == 1 and (not hist or #hist == 0) then
      nitro.put(colSenha, ry, "Nenhuma chamada registrada ainda.", PAL.dim, rowBg, w - 4)
    end
  end
end

return {
  title = "PainelSenhas",
  w = W,
  h = H,
  live = true,

  body = function(self, nitro)
    -- Area interna da janela (preserva a moldura e o botao [X] do Nitro OS)
    local ox, oy = self.x + 1, self.y + 1
    local w, h = math.max(20, (self.w or W) - 2), math.max(14, (self.h or H) - 2)

    if not self.iniciado then
      self.iniciado = true
      self.hist = self.hist or {}
      self.piscar = self.piscar or 0
      self.meuId = nil
      if type(nitro.net) == "table" and type(nitro.net.id) == "function" then
        local okId, id = pcall(nitro.net.id)
        if okId and id and tostring(id) ~= "" then
          self.meuId = tostring(id)
        end
      end
    end

    if not self.tentouPorta then
      abrirPorta(self, nitro)
    end

    -- Cabecalho pisca suavemente quando chega chamada nova
    local corCab = PAL.header
    if (self.piscar or 0) > 0 then
      self.piscar = self.piscar - 1
      if self.piscar % 2 == 0 then corCab = PAL.headerFlash end
    end

    -- Fundo geral
    nitro.rect(ox, oy, w, h, PAL.bg)

    -- Cabecalho (2 linhas)
    nitro.rect(ox, oy, w, 2, corCab)
    nitro.put(ox + 2, oy, "PAINEL DE ATENDIMENTO", PAL.text, corCab, 28)
    nitro.put(ox + 2, oy + 1, "PRONTO ATENDIMENTO", PAL.sub, corCab, 28)

    local badge = (self.portaAberta and "● " or "○ ") .. tostring(self.estadoRede or "OFFLINE")
    local bx = ox + w - #badge - 2
    if bx > ox + 26 then
      nitro.put(bx, oy, badge, self.estadoCor or PAL.dim, corCab, #badge)
    end

    local upStr = "UPTIME " .. formatUptime(nitro.uptime and nitro.uptime() or 0)
    local ux = ox + w - #upStr - 2
    if ux > ox + 26 then
      nitro.put(ux, oy + 1, upStr, PAL.dim, corCab, #upStr)
    end

    local a = self.atual
    local wide = (w >= 76)

    if wide then
      -- Layout TV Hospitalar (2 colunas)
      local rightW = 28
      local leftX = ox + 1
      local leftW = w - rightW - 3
      local rightX = leftX + leftW + 1

      -- Cartao Hero: ULTIMA SENHA CHAMADA
      local heroY, heroH = oy + 3, 9
      nitro.rect(leftX, heroY, leftW, heroH, PAL.heroBg)
      nitro.rect(leftX, heroY, leftW, 1, PAL.cardHead)
      nitro.put(leftX + 2, heroY, "ULTIMA SENHA CHAMADA", PAL.text, PAL.cardHead, 24)

      if a then
        local rInfo = infoRisco(a.risco)
        local tag = " " .. rInfo.label .. " "
        if leftW > 26 + #tag then
          nitro.rect(leftX + leftW - #tag - 1, heroY, #tag, 1, rInfo.cor)
          nitro.put(leftX + leftW - #tag - 1, heroY, tag, PAL.bg, rInfo.cor, #tag)
        end

        local largura = math.max(1, #a.id * 7 - 1)
        local gx = leftX + math.max(2, math.floor((leftW - largura) / 2))
        desenharGrande(nitro, gx, heroY + 2, a.id, PAL.gold, leftX + leftW - 2)

        local dest = "GUICHE " .. tostring(a.guiche or "-")
        if a.paciente then
          dest = dest .. "   |   " .. a.paciente
        end
        nitro.put(
          leftX + math.max(2, math.floor((leftW - #dest) / 2)),
          heroY + 8,
          dest,
          PAL.text,
          PAL.heroBg,
          leftW - 4
        )
      else
        local msg1 = "Aguardando a primeira chamada..."
        local msg2 = "Escutando na porta " .. PORTA
        nitro.put(leftX + math.max(2, math.floor((leftW - #msg1) / 2)), heroY + 4, msg1, PAL.text, PAL.heroBg, leftW - 4)
        nitro.put(leftX + math.max(2, math.floor((leftW - #msg2) / 2)), heroY + 6, msg2, PAL.sub, PAL.heroBg, leftW - 4)
      end

      -- Tabela de Historico (abaixo do Hero)
      local tabY = heroY + heroH + 1
      local tabMax = math.max(3, (oy + h - 2) - tabY)
      desenharTabela(nitro, leftX, tabY, leftW, tabMax, self.hist)

      -- Coluna Direita: TRIAGEM / CLASSIFICACAO DE RISCO
      local triY, triH = oy + 3, 8
      nitro.rect(rightX, triY, rightW, triH, PAL.card)
      nitro.rect(rightX, triY, rightW, 1, PAL.cardHead)
      nitro.put(rightX + 2, triY, "TRIAGEM / RISCO", PAL.text, PAL.cardHead, rightW - 4)

      local legenda = {
        { cor = PAL.err,    txt = "Vermelho: Emergencia" },
        { cor = PAL.orange, txt = "Laranja: M. Urgente" },
        { cor = PAL.warn,   txt = "Amarelo: Prioritario" },
        { cor = PAL.ok,     txt = "Verde: Normal" },
        { cor = PAL.info,   txt = "Azul: Nao Urgente" },
      }
      for idx, item in ipairs(legenda) do
        local ly = triY + 1 + idx
        if ly < triY + triH then
          nitro.put(rightX + 2, ly, "●", item.cor, PAL.card, 1)
          nitro.put(rightX + 4, ly, item.txt, PAL.text, PAL.card, rightW - 6)
        end
      end

      -- Coluna Direita Inferior: DADOS DO PAINEL (UUID completo em 2 linhas)
      local infoY = triY + triH + 1
      local infoH = math.max(6, (oy + h - 1) - infoY)
      nitro.rect(rightX, infoY, rightW, infoH, PAL.card)
      nitro.rect(rightX, infoY, rightW, 1, PAL.cardHead)
      nitro.put(rightX + 2, infoY, "DADOS DO PAINEL", PAL.text, PAL.cardHead, rightW - 4)

      local idTexto = self.meuId or (self.tipoRede == "Com fio" and "Placa com fio" or "-")
      local maxCol = rightW - 4
      if infoH >= 3 then
        nitro.put(rightX + 2, infoY + 2, "Rede: " .. tostring(self.tipoRede or "-"), PAL.sub, PAL.card, maxCol)
      end
      if infoH >= 5 then
        nitro.put(rightX + 2, infoY + 3, "ID do Painel:", PAL.dim, PAL.card, maxCol)
        nitro.put(rightX + 2, infoY + 4, idTexto:sub(1, maxCol), PAL.text, PAL.card, maxCol)
      end
      if infoH >= 6 and #idTexto > maxCol then
        nitro.put(rightX + 2, infoY + 5, idTexto:sub(maxCol + 1, maxCol * 2), PAL.text, PAL.card, maxCol)
      end
      if infoH >= 8 then
        nitro.put(rightX + 2, infoY + 7, "[F5] Reconectar porta", PAL.dim, PAL.card, maxCol)
      end
    else
      -- Layout compacto para telas menores (< 76 cols)
      local innerW = w - 2
      local innerX = ox + 1
      local heroY, heroH = oy + 3, 7
      nitro.rect(innerX, heroY, innerW, heroH, PAL.heroBg)
      nitro.rect(innerX, heroY, innerW, 1, PAL.cardHead)
      nitro.put(innerX + 2, heroY, "ULTIMA SENHA CHAMADA", PAL.text, PAL.cardHead, innerW - 4)

      if a then
        local rInfo = infoRisco(a.risco)
        local largura = math.max(1, #a.id * 7 - 1)
        local gx = innerX + math.max(2, math.floor((innerW - largura) / 2))
        desenharGrande(nitro, gx, heroY + 1, a.id, PAL.gold, innerX + innerW - 2)
        local info = rInfo.label .. "  |  GUICHE " .. tostring(a.guiche or "-")
        nitro.put(innerX + math.max(2, math.floor((innerW - #info) / 2)), heroY + 6, info, rInfo.cor, PAL.heroBg, innerW - 4)
      else
        nitro.put(innerX + 2, heroY + 3, "Aguardando a primeira chamada...", PAL.dim, PAL.heroBg, innerW - 4)
      end

      local legY = heroY + heroH + 1
      nitro.rect(innerX, legY, innerW, 1, PAL.card)
      nitro.put(innerX + 2,  legY, "●", PAL.err,  PAL.card, 1)
      nitro.put(innerX + 4,  legY, "Emergencia", PAL.text, PAL.card, 11)
      nitro.put(innerX + 16, legY, "●", PAL.warn, PAL.card, 1)
      nitro.put(innerX + 18, legY, "Prioritario", PAL.text, PAL.card, 12)
      nitro.put(innerX + 31, legY, "●", PAL.ok,   PAL.card, 1)
      nitro.put(innerX + 33, legY, "Normal", PAL.text, PAL.card, 8)

      local tabY = legY + 1
      local tabMax = math.max(2, (oy + h - 3) - tabY)
      desenharTabela(nitro, innerX, tabY, innerW, tabMax, self.hist)

      local idTexto = self.meuId or (self.tipoRede == "Com fio" and "Placa com fio" or "-")
      nitro.put(innerX, oy + h - 2, "ID: " .. idTexto .. "  |  [F5] Reconectar", PAL.sub, PAL.bg, innerW)
    end

    -- Rodape (ultima linha)
    nitro.rect(ox, oy + h - 1, w, 1, PAL.footer)
    local aviso = "FAVOR APRESENTAR DOCUMENTO COM FOTO AO SER CHAMADO. AGUARDE SUA SENHA."
    nitro.put(ox + math.max(1, math.floor((w - #aviso) / 2)), oy + h - 1, aviso, PAL.text, PAL.footer, w - 2)
  end,

  onModem = function(self, addr, port, dist, msg, nitro)
    if port ~= PORTA or type(msg) ~= "string" then return end
    self.hist = self.hist or {}
    local p = {}
    for campo in (msg .. "|"):gmatch("([^|]*)|") do p[#p + 1] = campo end

    if p[1] == "CHAMADA" and p[2] and p[2] ~= "" and p[5] then
      local seq = tonumber(p[5]) or 0
      if self.ultimoSeq == seq then return end
      self.ultimoSeq = seq
      local item = {
        id = tostring(p[2]):upper(),
        risco = tostring(p[3] or "verde"):lower(),
        guiche = tostring(p[4] or "-"),
        paciente = (p[6] and p[6] ~= "") and tostring(p[6]) or nil,
      }
      self.atual = item
      table.insert(self.hist, 1, item)
      while #self.hist > 8 do table.remove(self.hist) end
      self.piscar = 8
    elseif p[1] == "LIMPAR" then
      self.atual = nil
      self.hist = {}
      self.ultimoSeq = nil
      self.piscar = 0
    end
  end,

  onTouch = function(self, x, y, nitro)
    -- Clique no cabecalho interno tenta reconectar a porta 5020
    local oy = self.y + 1
    if y >= oy and y <= oy + 1 then
      abrirPorta(self, nitro)
      return true
    end
    return false
  end,

  onKey = function(self, char, code, nitro)
    if code == 1 then return false end
    -- F5: tenta abrir a porta de novo
    if code == 63 then
      abrirPorta(self, nitro)
      return true
    end
    return true
  end,
}
