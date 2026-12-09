-- name: GuicheControl
-- desc: Controla a fila e envia as chamadas ao painel pela rede
-- ver: 2.1
-- LIMITES:
-- - A fila fica em /Download/fila/. As chamadas vao ao painel pela rede (porta 5020).
-- - Configure o painel uma vez: /guiche painel <endereco>.
-- - Risco: vermelho (E-), laranja (M-), amarelo (U-), verde (N-), azul (B-).
-- - Nao usa som: o alerta e so visual (o Painel pisca quando a chamada muda).

local DIR   = "/Download/fila"
local FILA  = DIR .. "/fila.txt"
local ATUAL = DIR .. "/atual.txt"
local SEQ   = DIR .. "/seq.txt"
local PORTA = 5020

local PAL = {
  bg       = 0x0A1628,
  header   = 0x0F2942,
  card     = 0x11243E,
  cardHead = 0x1B4370,
  heroBg   = 0x14365D,
  rowA     = 0x132946,
  rowB     = 0x0E2038,
  text     = 0xF8FAFC,
  sub      = 0x93C5FD,
  dim      = 0x94A3B8,
  gold     = 0xFFD166,
  ok       = 0x22C55E,
  warn     = 0xFACC15,
  orange   = 0xF97316,
  err      = 0xEF4444,
  info     = 0x3B82F6,
  btnBg    = 0x1E3A5F,
  footer   = 0x1B4370,
}

local RISCO = {
  vermelho = { letra = "E", peso = 5, label = "EMERGENCIA",    cor = PAL.err },
  laranja  = { letra = "M", peso = 4, label = "MUITO URGENTE", cor = PAL.orange },
  amarelo  = { letra = "U", peso = 3, label = "PRIORITARIO",   cor = PAL.warn },
  verde    = { letra = "N", peso = 2, label = "NORMAL",        cor = PAL.ok },
  azul     = { letra = "B", peso = 1, label = "NAO URGENTE",   cor = PAL.info },
}

local function lerLinhas(nitro, caminho)
  local t = nitro.readFile(caminho)
  local out = {}
  if type(t) == "string" then
    for l in t:gmatch("[^\n]+") do out[#out + 1] = l end
  end
  return out
end

local function gravarLinhas(nitro, caminho, linhas)
  nitro.mkdir("/Download")
  nitro.mkdir(DIR)
  return nitro.writeFile(caminho, table.concat(linhas, "\n") .. "\n")
end

local function proximaSeq(nitro)
  local n = tonumber(lerLinhas(nitro, SEQ)[1]) or 0
  n = n + 1
  gravarLinhas(nitro, SEQ, { tostring(n) })
  return n
end

-- Cada linha da fila: id|risco|status|guiche|seq|paciente
local function lerFila(nitro)
  local itens = {}
  for _, l in ipairs(lerLinhas(nitro, FILA)) do
    local p = {}
    for campo in (l .. "|"):gmatch("([^|]*)|") do p[#p + 1] = campo end
    if p[1] and p[1] ~= "" then
      itens[#itens + 1] = {
        id = p[1],
        risco = tostring(p[2] or "verde"):lower(),
        status = p[3] or "espera",
        guiche = p[4] or "-",
        seq = tonumber(p[5]) or 0,
        paciente = (p[6] and p[6] ~= "") and p[6] or nil,
      }
    end
  end
  return itens
end

local function salvarFila(nitro, itens)
  local linhas = {}
  for _, it in ipairs(itens) do
    linhas[#linhas + 1] = table.concat({
      it.id,
      it.risco,
      it.status,
      it.guiche,
      tostring(it.seq),
      it.paciente or "",
    }, "|")
  end
  return gravarLinhas(nitro, FILA, linhas)
end

local function enviarPainel(nitro, texto)
  local cfg = nitro.cfg and nitro.cfg.load("painel")
  local addr = cfg and cfg.endereco
  if not addr or addr == "" then
    return false, "painel nao configurado"
  end

  local n = nitro.net
  if type(n) == "table" and type(n.card) == "function" and n.card() then
    local pOk, okDoor = pcall(n.door, PORTA)
    if pOk and okDoor then
      local ok, motivo = n.sendDoor(addr, PORTA, texto)
      if ok then return true end
      return false, motivo or "falha ao enviar (sem fio)"
    end
  end

  local wd = nitro.wired
  if type(wd) == "table" and type(wd.card) == "function" and wd.card() then
    local pOk, okDoor = pcall(wd.door, PORTA)
    if pOk and okDoor then
      local ok, motivo = wd.send(addr, PORTA, texto)
      if ok then return true end
      return false, motivo or "falha ao enviar (com fio)"
    end
  end

  local temPlaca = (type(n) == "table" and type(n.card) == "function" and n.card())
    or (type(wd) == "table" and type(wd.card) == "function" and wd.card())
  if not temPlaca then
    return false, "sem placa de rede"
  end
  return false, "porta 5020 recusada"
end

local function emitir(nitro, risco, paciente)
  risco = tostring(risco or ""):lower()
  local r = RISCO[risco]
  if not r then
    return nil, "risco invalido: vermelho, laranja, amarelo, verde ou azul"
  end
  local nome = (type(paciente) == "string" and paciente:match("^%s*(.-)%s*$")) or ""
  if nome == "" then nome = nil else nome = nome:gsub("|", " ") end

  local seq = proximaSeq(nitro)
  local id = string.format("%s-%03d", r.letra, seq)
  local itens = lerFila(nitro)
  itens[#itens + 1] = {
    id = id,
    risco = risco,
    status = "espera",
    guiche = "-",
    seq = seq,
    paciente = nome,
  }
  salvarFila(nitro, itens)
  return "Senha emitida: " .. id .. " (" .. r.label .. ")"
end

local function escolherProxima(itens)
  local melhor, melhorIdx = nil, nil
  for i, it in ipairs(itens) do
    if it.status == "espera" then
      local peso = RISCO[it.risco] and RISCO[it.risco].peso or 0
      if not melhor or peso > melhor or (peso == melhor and it.seq < itens[melhorIdx].seq) then
        melhor, melhorIdx = peso, i
      end
    end
  end
  return melhorIdx
end

local function listarEspera(itens)
  local espera = {}
  for _, it in ipairs(itens) do
    if it.status == "espera" then
      espera[#espera + 1] = it
    end
  end
  table.sort(espera, function(a, b)
    local pa = RISCO[a.risco] and RISCO[a.risco].peso or 0
    local pb = RISCO[b.risco] and RISCO[b.risco].peso or 0
    if pa ~= pb then return pa > pb end
    return a.seq < b.seq
  end)
  return espera
end

local function montarMsgChamada(id, risco, guiche, seq, paciente)
  local base = "CHAMADA|" .. id .. "|" .. risco .. "|" .. guiche .. "|" .. tostring(seq)
  if paciente and paciente ~= "" then
    return base .. "|" .. paciente
  end
  return base
end

local function chamar(nitro, guiche, idEspecifico)
  local g = tonumber(guiche)
  if not g or g < 1 or g > 99 then
    return nil, "guiche invalido: use um numero de 1 a 99"
  end
  local itens = lerFila(nitro)
  local idx
  if idEspecifico and idEspecifico ~= "" then
    local alvo = idEspecifico:upper()
    for i, it in ipairs(itens) do
      if it.id:upper() == alvo and it.status == "espera" then idx = i end
    end
    if not idx then return nil, "senha nao esta em espera: " .. idEspecifico end
  else
    idx = escolherProxima(itens)
    if not idx then return nil, "nenhuma senha em espera" end
  end
  local it = itens[idx]
  it.status = "chamada"
  it.guiche = tostring(g)
  it.seq = proximaSeq(nitro)
  salvarFila(nitro, itens)

  local pac = it.paciente or ""
  gravarLinhas(nitro, ATUAL, { table.concat({ it.id, it.risco, it.guiche, tostring(it.seq), pac }, "|") })
  local okP, errP = enviarPainel(nitro, montarMsgChamada(it.id, it.risco, it.guiche, it.seq, pac))
  return "Chamada: " .. it.id .. " -> Guiche " .. it.guiche .. (okP and " (enviada ao painel)" or (" (" .. errP .. ")"))
end

local function repetir(nitro)
  local atual = lerLinhas(nitro, ATUAL)[1]
  if not atual then return nil, "nada chamado ainda" end
  local p = {}
  for campo in (atual .. "|"):gmatch("([^|]*)|") do p[#p + 1] = campo end
  local id, risco, guiche, pac = p[1], p[2], p[3], p[5]
  if not id or id == "" then return nil, "chamada invalida" end
  local seq = proximaSeq(nitro)
  gravarLinhas(nitro, ATUAL, { table.concat({ id, risco or "verde", guiche or "1", tostring(seq), pac or "" }, "|") })
  local okP, errP = enviarPainel(nitro, montarMsgChamada(id, risco or "verde", guiche or "1", seq, pac))
  return "Alerta repetido: " .. id .. (okP and " (enviado ao painel)" or (" (" .. errP .. ")"))
end

local function zerar(nitro)
  gravarLinhas(nitro, FILA, {})
  gravarLinhas(nitro, ATUAL, {})
  enviarPainel(nitro, "LIMPAR|" .. tostring(proximaSeq(nitro)))
  return "Fila zerada."
end

local function resumo(nitro)
  local itens = lerFila(nitro)
  local cont = { vermelho = 0, laranja = 0, amarelo = 0, verde = 0, azul = 0 }
  for _, it in ipairs(itens) do
    if it.status == "espera" and cont[it.risco] ~= nil then
      cont[it.risco] = cont[it.risco] + 1
    end
  end
  return string.format("Vm:%d Lr:%d Am:%d Vd:%d Az:%d",
    cont.vermelho, cont.laranja, cont.amarelo, cont.verde, cont.azul), cont
end

local function addBtn(btns, nitro, x, y, w, label, fg, bg, action)
  nitro.rect(x, y, w, 1, bg)
  nitro.put(x + 1, y, label, fg, bg, w - 2)
  btns[#btns + 1] = { x = x, y = y, w = w, action = action }
end

return {
  title = "GuicheControl",
  w = 78,
  h = 24,

  body = function(self, nitro)
    local ox, oy = self.x + 1, self.y + 1
    local w, h = math.max(44, (self.w or 78) - 2), math.max(16, (self.h or 24) - 2)
    if self.guiche == nil then self.guiche = 1 end
    self._btns = {}

    nitro.rect(ox, oy, w, h, PAL.bg)

    -- Cabecalho (2 linhas)
    nitro.rect(ox, oy, w, 2, PAL.header)
    nitro.put(ox + 2, oy, "GUICHE CONTROL", PAL.text, PAL.header, 24)
    nitro.put(ox + 2, oy + 1, "RECEPCAO E CHAMADA DE SENHAS", PAL.sub, PAL.header, 32)

    local cfgP = nitro.cfg and nitro.cfg.load("painel")
    local painelAddr = cfgP and cfgP.endereco
    local statusTxt = painelAddr and "● PAINEL CONFIGURADO" or "○ PAINEL NAO CONFIGURADO"
    local statusCor = painelAddr and PAL.ok or PAL.warn
    nitro.put(ox + w - #statusTxt - 2, oy, statusTxt, statusCor, PAL.header, #statusTxt)

    local gxRight = ox + w - 2
    addBtn(self._btns, nitro, gxRight - 3, oy + 1, 3, "+", PAL.text, PAL.cardHead, "g_plus")
    local gStr = string.format(" GUICHE %02d ", self.guiche)
    nitro.put(gxRight - 3 - #gStr, oy + 1, gStr, PAL.gold, PAL.header, #gStr)
    addBtn(self._btns, nitro, gxRight - 6 - #gStr, oy + 1, 3, "-", PAL.text, PAL.cardHead, "g_minus")

    -- Cartao Chamada Atual
    local curY = oy + 3
    nitro.rect(ox + 1, curY, w - 2, 3, PAL.heroBg)
    nitro.rect(ox + 1, curY, w - 2, 1, PAL.cardHead)
    nitro.put(ox + 3, curY, "ULTIMA CHAMADA ENVIADA", PAL.text, PAL.cardHead, 26)

    local atual = lerLinhas(nitro, ATUAL)[1]
    if atual then
      local p = {}
      for campo in (atual .. "|"):gmatch("([^|]*)|") do p[#p + 1] = campo end
      local id, risco, guiche, pac = p[1], p[2], p[3], p[5]
      local rInfo = RISCO[tostring(risco or "verde"):lower()] or RISCO.verde
      local tag = " " .. rInfo.label .. " "
      nitro.rect(ox + w - #tag - 2, curY, #tag, 1, rInfo.cor)
      nitro.put(ox + w - #tag - 2, curY, tag, PAL.bg, rInfo.cor, #tag)
      nitro.put(ox + 3, curY + 1, "SENHA: " .. (id or "-"), PAL.gold, PAL.heroBg, 18)
      local info = "GUICHE " .. (guiche or "-")
      if pac and pac ~= "" then info = info .. " | " .. pac end
      nitro.put(ox + 22, curY + 1, info, PAL.text, PAL.heroBg, w - 25)
    else
      nitro.put(ox + 3, curY + 1, "Nenhuma chamada realizada ainda.", PAL.dim, PAL.heroBg, w - 6)
    end

    -- Area principal em 2 colunas
    local topY = curY + 4
    local leftW = math.floor((w - 3) * 0.48)
    local rightW = (w - 3) - leftW
    local leftX = ox + 1
    local rightX = leftX + leftW + 1
    local boxH = math.max(9, (oy + h - 4) - topY)

    -- Coluna Esquerda: 5 niveis + acoes
    nitro.rect(leftX, topY, leftW, boxH, PAL.card)
    nitro.rect(leftX, topY, leftW, 1, PAL.cardHead)
    nitro.put(leftX + 2, topY, "OPERACAO DO GUICHE", PAL.text, PAL.cardHead, leftW - 4)

    local bw = leftW - 4
    local botoes = {
      { row = 1, txt = "[1] Emergencia (Vm)",    fg = PAL.err,    bg = PAL.btnBg,    act = "emit_vermelho" },
      { row = 2, txt = "[2] M. Urgente (Lr)",    fg = PAL.orange, bg = PAL.btnBg,    act = "emit_laranja" },
      { row = 3, txt = "[3] Prioritario (Am)",   fg = PAL.warn,   bg = PAL.btnBg,    act = "emit_amarelo" },
      { row = 4, txt = "[4] Normal (Vd)",        fg = PAL.ok,     bg = PAL.btnBg,    act = "emit_verde" },
      { row = 5, txt = "[5] Nao Urgente (Az)",   fg = PAL.info,   bg = PAL.btnBg,    act = "emit_azul" },
      { row = 6, txt = "[C] CHAMAR PROXIMA",     fg = PAL.bg,     bg = PAL.gold,     act = "chamar" },
      { row = 7, txt = "[R] REPETIR ALERTA",     fg = PAL.text,   bg = PAL.cardHead, act = "repetir" },
      { row = 8, txt = "[Z] ZERAR FILA",         fg = PAL.err,    bg = PAL.rowB,     act = "zerar" },
    }
    for _, b in ipairs(botoes) do
      if topY + b.row < topY + boxH then
        addBtn(self._btns, nitro, leftX + 2, topY + b.row, bw, b.txt, b.fg, b.bg, b.act)
      end
    end

    -- Coluna Direita: FILA DE ESPERA
    nitro.rect(rightX, topY, rightW, boxH, PAL.card)
    nitro.rect(rightX, topY, rightW, 1, PAL.cardHead)
    nitro.put(rightX + 2, topY, "FILA DE ESPERA", PAL.text, PAL.cardHead, rightW - 4)

    local itens = lerFila(nitro)
    local espera = listarEspera(itens)
    local contStr = resumo(nitro)
    if boxH >= 3 then
      nitro.put(rightX + 2, topY + 1, contStr, PAL.sub, PAL.card, rightW - 4)
    end

    local maxList = boxH - 3
    for i = 1, maxList do
      local ry = topY + 2 + i
      local rowBg = (i % 2 == 1) and PAL.rowA or PAL.rowB
      nitro.rect(rightX, ry, rightW, 1, rowBg)
      local it = espera[i]
      if it then
        local rInfo = RISCO[it.risco] or RISCO.verde
        nitro.put(rightX, ry, "▌", rInfo.cor, rowBg, 1)
        nitro.put(rightX + 2, ry, it.id, rInfo.cor, rowBg, 8)
        local desc = (it.paciente and it.paciente ~= "") and it.paciente or rInfo.label
        nitro.put(rightX + 11, ry, desc, PAL.text, rowBg, rightW - 13)
      elseif i == 1 then
        nitro.put(rightX + 2, ry, "(fila vazia)", PAL.dim, rowBg, rightW - 4)
      end
    end

    -- Barra de feedback e endereco do painel
    local msgY = oy + h - 3
    nitro.put(ox + 2, msgY, "Painel ID: " .. (painelAddr or "use /guiche painel <ID>"), PAL.sub, PAL.bg, w - 4)
    if self.msg then
      nitro.put(ox + 2, msgY + 1, self.msg, self.msgCor or PAL.text, PAL.bg, w - 4)
    end

    -- Rodape
    nitro.rect(ox, oy + h - 1, w, 1, PAL.footer)
    local rodape = "1-5 Emitir | C Chamar | R Repetir | Z Zerar | +/- Guiche | Esc Sair"
    nitro.put(ox + math.max(1, math.floor((w - #rodape) / 2)), oy + h - 1, rodape, PAL.text, PAL.footer, w - 2)
  end,

  _exec = function(self, action, nitro)
    local ok, msg
    if action == "emit_vermelho" then ok, msg = emitir(nitro, "vermelho")
    elseif action == "emit_laranja" then ok, msg = emitir(nitro, "laranja")
    elseif action == "emit_amarelo" then ok, msg = emitir(nitro, "amarelo")
    elseif action == "emit_verde" then ok, msg = emitir(nitro, "verde")
    elseif action == "emit_azul" then ok, msg = emitir(nitro, "azul")
    elseif action == "chamar" then ok, msg = chamar(nitro, self.guiche)
    elseif action == "repetir" then ok, msg = repetir(nitro)
    elseif action == "zerar" then ok, msg = zerar(nitro)
    elseif action == "g_plus" then self.guiche = math.min(99, (self.guiche or 1) + 1); return true
    elseif action == "g_minus" then self.guiche = math.max(1, (self.guiche or 1) - 1); return true
    end

    if ok then
      self.msg = ok
      self.msgCor = PAL.ok
    elseif msg then
      self.msg = msg
      self.msgCor = PAL.err
    end
    return true
  end,

  onTouch = function(self, x, y, nitro)
    if not self._btns then return false end
    for _, b in ipairs(self._btns) do
      if y == b.y and x >= b.x and x < b.x + b.w then
        return self:_exec(b.action, nitro)
      end
    end
    return false
  end,

  onKey = function(self, char, code, nitro)
    if code == 1 then return false end
    local ch = type(char) == "number" and string.char(char) or ""
    if ch == "1" then return self:_exec("emit_vermelho", nitro)
    elseif ch == "2" then return self:_exec("emit_laranja", nitro)
    elseif ch == "3" then return self:_exec("emit_amarelo", nitro)
    elseif ch == "4" then return self:_exec("emit_verde", nitro)
    elseif ch == "5" then return self:_exec("emit_azul", nitro)
    elseif ch == "c" or ch == "C" then return self:_exec("chamar", nitro)
    elseif ch == "r" or ch == "R" then return self:_exec("repetir", nitro)
    elseif ch == "z" or ch == "Z" then return self:_exec("zerar", nitro)
    elseif ch == "+" then return self:_exec("g_plus", nitro)
    elseif ch == "-" then return self:_exec("g_minus", nitro)
    end
    return true
  end,

  commands = {
    -- /guiche nova vermelho|laranja|amarelo|verde|azul [nome do paciente]
    nova = function(args, nitro)
      local risco, pac = "", ""
      if type(args) == "string" then
        risco, pac = args:match("^(%S+)%s*(.*)$")
      end
      local r, e = emitir(nitro, risco or "", pac)
      return r or e
    end,
    -- /guiche chamar 1 (ou /guiche chamar 1 E-003)
    chamar = function(args, nitro)
      local guiche, id
      if type(args) == "string" then
        guiche, id = args:match("^(%S+)%s*(%S*)")
      end
      local r, e = chamar(nitro, guiche, id)
      return r or e
    end,
    -- /guiche painel <endereco>
    painel = function(args, nitro)
      local endereco = (type(args) == "string" and args:match("^(%S+)")) or ""
      if endereco == "" then
        local cfg = nitro.cfg and nitro.cfg.load("painel")
        return "Painel: " .. ((cfg and cfg.endereco) or "nao configurado")
      end
      if not nitro.cfg then return "Sem armazenamento de configuracao." end
      if #endereco < 12 or not endereco:match("^[%w%-]+$") then
        return "endereco invalido: use o ID completo que aparece no painel (nao a porta)"
      end
      nitro.cfg.save("painel", { endereco = endereco })
      return "Painel configurado: " .. endereco
    end,
    zerar = function(args, nitro) return zerar(nitro) end,
    fila = function(args, nitro) return (resumo(nitro)) end,
    repetir = function(args, nitro)
      local r, e = repetir(nitro)
      return r or e
    end,
  },
}
