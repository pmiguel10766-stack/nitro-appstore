-- name: Radar Meteorologico
-- desc: Radar meteorologico Nitro OS (porta 5434, janela grande, ASCII seguro)

local PORTA = 5434
local MAX_PACOTE = 256
local MAX_PARTES = 12
local MAX_PTS = 8
local MAX_TORRES = 8
local MAX_POLIS = 6
local MAX_HIST = 14
local NOTIFY_JANELA = 60
local NOTIFY_MAX = 6

local CAMADAS = { "ref", "vel", "det", "alert" }
local NOMES_CAMADA = {
  ref   = "Refletividade (dBZ)",
  vel   = "Doppler (Vento)",
  det   = "Detritos (CC)",
  alert = "Alertas Oficiais",
}
local NOMES_CURTOS = {
  ref   = "REF",
  vel   = "VEL",
  det   = "CC",
  alert = "ALR",
}

local PALETA = {
  bg       = 0x060C14,
  mapBg    = 0x08111D,
  gridFg   = 0x16293F,
  gridDot  = 0x1E3A56,
  sideBg   = 0x0B1524,
  panelBg  = 0x0F1E32,
  tabBg    = 0x13263E,
  tabAct   = 0x22D3EE,
  rowAlt   = 0x0C1829,
  barBg    = 0x050A11,
  border   = 0x15273D,
  sep      = 0x1F3A56,
  text     = 0xE8F1FA,
  dim      = 0x7E9AB8,
  muted    = 0x4E6884,
  accent   = 0x22D3EE,
  beam     = 0x1EA672,
  beamHi   = 0x34D399,
  ok       = 0x10B981,
  watch    = 0xF59E0B,
  warn     = 0xEF4444,
  emerg    = 0xEC4899,
  rainLow  = 0x115E48,
  rainMed  = 0x22C55E,
  rainHi   = 0xEAB308,
  rainSev  = 0xF97316,
  rainCore = 0xEF4444,
  hail     = 0xD946EF,
  velIn    = 0x10B981,
  velInHi  = 0x00F59B,
  velOut   = 0xEF4444,
  velOutHi = 0xFF6B6B,
  ccNorm   = 0x2563EB,
  ccLow    = 0x9333EA,
  ccDebris = 0xF472B6,
}

local COR_MAPA = {
  verde    = 0x10B981,
  azul     = 0x38BDF8,
  amarelo  = 0xF59E0B,
  laranja  = 0xF97316,
  vermelho = 0xEF4444,
  roxo     = 0xA855F7,
  magenta  = 0xEC4899,
  cinza    = 0x64748B,
}

local LEGENDA = {
  ref = {
    { 0x115E48, "15-30", "Fraca"   },
    { 0x22C55E, "30-45", "Mod."    },
    { 0xEAB308, "45-55", "Forte"   },
    { 0xF97316, "55-65", "Severa"  },
    { 0xEF4444, "65-70", "Extrema" },
    { 0xD946EF, "70+",   "Granizo" },
  },
  vel = {
    { 0x00F59B, "-60kt", "Aprox."  },
    { 0x10B981, "-25kt", "Leve -"  },
    { 0x475569, "  0kt", "Calmo"   },
    { 0xEF4444, "+25kt", "Leve +"  },
    { 0xFF6B6B, "+60kt", "Afast."  },
  },
  det = {
    { 0x2563EB, "0.98+", "Chuva"   },
    { 0x9333EA, "0.85",  "Misto"   },
    { 0xEC4899, "0.60",  "Detrito" },
    { 0xF472B6, "<0.50", "Nuvem!"  },
  },
  alert = {
    { 0xEC4899, "EMERG", "Emerg."  },
    { 0xEF4444, "AVISO", "Aviso"   },
    { 0xF59E0B, "OBS  ", "Observ." },
    { 0x10B981, "OK   ", "Estavel" },
  },
}

local function numSeguro(v, padrao)
  if type(v) == "number" and v == v and v > -1e9 and v < 1e9 then
    return math.floor(v)
  end
  return padrao
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function sanitizar(txt, maxLen)
  if type(txt) ~= "string" then return "" end
  local lim = maxLen or 64
  if #txt > lim then txt = string.sub(txt, 1, lim) end
  local out = {}
  for i = 1, #txt do
    local b = string.byte(txt, i)
    if b >= 32 and b <= 126 then
      out[#out + 1] = string.char(b)
    end
  end
  return table.concat(out)
end

local function corDe(nome, fallback)
  if type(nome) == "string" and COR_MAPA[nome] then
    return COR_MAPA[nome]
  end
  return fallback
end

local function corAlerta(alerta, corTorre)
  if type(corTorre) == "string" and COR_MAPA[corTorre] then
    return COR_MAPA[corTorre]
  end
  if alerta == "emerg" then return PALETA.emerg end
  if alerta == "warn"  then return PALETA.warn end
  if alerta == "watch" then return PALETA.watch end
  return PALETA.ok
end

local function labelAlerta(alerta)
  if alerta == "emerg" then return "EMERG" end
  if alerta == "warn"  then return "AVISO" end
  if alerta == "watch" then return "OBS"   end
  return "OK"
end

local function normKey(ch)
  if type(ch) == "number" then return ch end
  if type(ch) == "string" and #ch > 0 then return string.byte(ch, 1) end
  return -1
end

local function agoraSeg(nitro)
  if nitro and type(nitro.uptime) == "function" then
    local ok, v = pcall(nitro.uptime)
    if ok and type(v) == "number" and v == v then
      return math.floor(v)
    end
  end
  return 0
end

local function formatHora(nitro)
  local seg = agoraSeg(nitro)
  local h = math.floor(seg / 3600) % 24
  local m = math.floor(seg / 60) % 60
  local s = seg % 60
  return string.format("%02d:%02d:%02d", h, m, s)
end

local function ehPacoteRadar(v)
  return type(v) == "string"
    and (string.sub(v, 1, 4) == "RAD|" or string.sub(v, 1, 5) == "POLY|")
end

local function extrairPacote(...)
  local args = { ... }
  for i = 1, #args do
    if ehPacoteRadar(args[i]) then
      return args[i]
    end
  end
  return nil
end

local function splitPipeLimit(linha)
  local t = {}
  local pos = 1
  local n = #linha
  while #t < MAX_PARTES do
    local i = string.find(linha, "|", pos, true)
    if not i then
      t[#t + 1] = string.sub(linha, pos, n)
      break
    end
    t[#t + 1] = string.sub(linha, pos, i - 1)
    pos = i + 1
  end
  return t
end

local function parseKV(partes)
  local obj = {}
  for i = 2, #partes do
    local k, v = string.match(partes[i], "^([%a_][%w_]*)=(.*)$")
    if k and #k <= 12 then
      obj[k] = sanitizar(v, 80)
    end
  end
  return obj
end

local function parsePontos(txt)
  local pts = {}
  if type(txt) ~= "string" or txt == "" then return pts end
  local pos = 1
  while #pts < MAX_PTS do
    local i = string.find(txt, ";", pos, true)
    local par = i and string.sub(txt, pos, i - 1) or string.sub(txt, pos)
    local x, y = string.match(par, "^(%d+),(%d+)$")
    if x and y then
      local nx = tonumber(x)
      local ny = tonumber(y)
      if nx and ny and nx >= 0 and nx <= 120 and ny >= 0 and ny <= 60 then
        pts[#pts + 1] = { math.floor(nx), math.floor(ny) }
      end
    end
    if not i then break end
    pos = i + 1
  end
  return pts
end

local function ensureState(self)
  if self._radInit then return end
  self._radInit = true
  self.torres = {}
  self.ordemTorres = {}
  self.polis = {}
  self.hist = {}
  self.camIdx = 1
  self.semMapa = false
  self.beamStep = 1
  self.bannerTexto = "Aguardando sinal na porta " .. PORTA .. "..."
  self.bannerAlerta = "ok"
  self.bannerCor = PALETA.ok
  self.ultimoNotify = ""
  self.notifyTimes = {}
  self.tentouPorta = false
  self.wifiAberta = false
  self.caboAberta = false
  self.rxCount = 0
  self.tabHits = {}
  self._nitro = nil
end

local function abrirPortas(self, nitro, forcar)
  if self.tentouPorta and not forcar then return end
  self.tentouPorta = true

  local net = nitro and nitro.net
  if type(net) == "table" and type(net.door) == "function" then
    local ok, res = pcall(net.door, PORTA)
    self.wifiAberta = ok and (res ~= false)
  end

  local wired = nitro and nitro.wired
  if type(wired) == "table" and type(wired.door) == "function" then
    local ok, res = pcall(wired.door, PORTA)
    self.caboAberta = ok and (res ~= false)
  end
end

local function statusPorta(self)
  if self.wifiAberta and self.caboAberta then return "WIFI+CABO" end
  if self.wifiAberta then return "WIFI" end
  if self.caboAberta then return "CABO" end
  return "FECHADA"
end

local function pushHist(self, msg, hora, nivel)
  local txt = hora and (string.sub(hora, 4, 8) .. " " .. msg) or msg
  table.insert(self.hist, 1, { txt = sanitizar(txt, 48), nivel = nivel or "ok" })
  while #self.hist > MAX_HIST do
    table.remove(self.hist)
  end
end

local function podeNotificar(self, nitro)
  local agora = agoraSeg(nitro)
  local kept = {}
  for i = 1, #self.notifyTimes do
    local t = self.notifyTimes[i]
    if (agora - t) < NOTIFY_JANELA then
      kept[#kept + 1] = t
    end
  end
  self.notifyTimes = kept
  if #self.notifyTimes >= NOTIFY_MAX then return false end
  self.notifyTimes[#self.notifyTimes + 1] = agora
  return true
end

local function atualizarBanner(self, nitro, alerta, cor, msg)
  self.bannerAlerta = alerta or "ok"
  self.bannerCor = corAlerta(alerta, cor)
  self.bannerTexto = sanitizar(msg or "Sem alerta ativo", 80)

  if (alerta == "warn" or alerta == "emerg") and nitro and type(nitro.notify) == "function" then
    local prefixo = (alerta == "emerg") and "EMERG: " or "ALERTA: "
    local resumo = sanitizar(prefixo .. (msg or ""), 40)
    if resumo ~= self.ultimoNotify and podeNotificar(self, nitro) then
      self.ultimoNotify = resumo
      pcall(nitro.notify, resumo, alerta == "emerg" and "err" or "warn")
    end
  end
end

local function processarPacote(self, nitro, texto)
  if type(texto) ~= "string" then return false end
  if #texto == 0 or #texto > MAX_PACOTE then return false end
  if not ehPacoteRadar(texto) then return false end

  local partes = splitPipeLimit(texto)
  local tipo = partes[1]
  local kv = parseKV(partes)
  local hora = formatHora(nitro)

  if tipo == "RAD" and kv.id and kv.id ~= "" then
    local id = sanitizar(kv.id, 8)
    if id == "" then return false end
    local t = self.torres[id]
    if not t then
      if #self.ordemTorres >= MAX_TORRES then
        local antigo = table.remove(self.ordemTorres, 1)
        self.torres[antigo] = nil
      end
      self.ordemTorres[#self.ordemTorres + 1] = id
      t = {}
      self.torres[id] = t
    end

    local alerta = kv.alerta or "ok"
    if alerta ~= "ok" and alerta ~= "watch" and alerta ~= "warn" and alerta ~= "emerg" then
      alerta = "ok"
    end

    t.id = id
    t.nome = (kv.nome and kv.nome ~= "") and sanitizar(kv.nome, 16) or id
    t.x = clamp(numSeguro(tonumber(kv.x), 2), 0, 120)
    t.y = clamp(numSeguro(tonumber(kv.y), 2), 0, 60)
    t.cor = (kv.cor and COR_MAPA[kv.cor]) and kv.cor or "verde"
    t.alerta = alerta
    t.msg = sanitizar(kv.msg or "", 48)
    t.hora = hora

    self.rxCount = self.rxCount + 1
    if alerta == "warn" or alerta == "emerg" or alerta == "watch" then
      atualizarBanner(self, nitro, alerta, t.cor, t.nome .. " - " .. t.msg)
    elseif self.bannerAlerta == "ok" then
      self.bannerTexto = t.nome .. ": " .. (t.msg ~= "" and t.msg or "Operacao normal")
    end
    pushHist(self, id .. " " .. (t.msg ~= "" and t.msg or alerta), hora, alerta)
    return true

  elseif tipo == "POLY" and kv.id and kv.id ~= "" then
    local id = sanitizar(kv.id, 8)
    if id == "" then return false end
    if kv.del == "1" then
      for i = #self.polis, 1, -1 do
        if self.polis[i].id == id then
          table.remove(self.polis, i)
        end
      end
      self.rxCount = self.rxCount + 1
      pushHist(self, id .. " encerrado", hora, "ok")
      return true
    end

    local pts = parsePontos(kv.pts)
    if #pts < 2 then return false end

    local alerta = kv.alerta or "watch"
    if alerta ~= "ok" and alerta ~= "watch" and alerta ~= "warn" and alerta ~= "emerg" then
      alerta = "watch"
    end

    local p = {
      id = id,
      torre = sanitizar(kv.torre or "?", 8),
      alerta = alerta,
      cor = corAlerta(alerta, kv.cor),
      pts = pts,
      msg = sanitizar(kv.msg or "Poligono de alerta", 48),
    }

    local substituido = false
    for i = 1, #self.polis do
      if self.polis[i].id == id then
        self.polis[i] = p
        substituido = true
        break
      end
    end
    if not substituido then
      if #self.polis >= MAX_POLIS then table.remove(self.polis, 1) end
      self.polis[#self.polis + 1] = p
    end

    self.rxCount = self.rxCount + 1
    if alerta == "warn" or alerta == "emerg" or alerta == "watch" then
      atualizarBanner(self, nitro, alerta, kv.cor, p.msg)
    end
    pushHist(self, id .. " " .. p.msg, hora, alerta)
    return true
  end

  return false
end

local function drenarCanal(self, nitro, canal)
  if type(canal) ~= "table" then return end
  local fn = canal.recv or canal.pull or canal.pop or canal.read or canal.get
  if type(fn) ~= "function" then return end
  for _ = 1, 8 do
    local res = { pcall(fn, PORTA) }
    if not res[1] or res[2] == nil then break end
    local msg = nil
    for i = 2, #res do
      if ehPacoteRadar(res[i]) then
        msg = res[i]
        break
      end
    end
    if msg then
      processarPacote(self, nitro, msg)
    else
      break
    end
  end
end

local function pollRede(self, nitro)
  drenarCanal(self, nitro, nitro and nitro.net)
  drenarCanal(self, nitro, nitro and nitro.wired)
end

local function injetarDemo(self, nitro)
  processarPacote(self, nitro, "RAD|id=T1|nome=Torre Norte|x=11|y=5|cor=vermelho|alerta=warn|msg=Rotacao forte setor N")
  processarPacote(self, nitro, "RAD|id=T2|nome=Torre Sul|x=31|y=11|cor=verde|alerta=ok|msg=Ceu estavel")
  processarPacote(self, nitro, "RAD|id=T3|nome=Torre Leste|x=24|y=4|cor=amarelo|alerta=watch|msg=Chuva forte avancando")
  processarPacote(self, nitro, "POLY|id=P1|torre=T1|alerta=warn|cor=vermelho|pts=5,2;19,2;21,8;7,9|msg=Aviso de Tornado - Abrigo")
  processarPacote(self, nitro, "POLY|id=P2|torre=T3|alerta=watch|cor=amarelo|pts=20,2;32,2;33,7;21,7|msg=Observacao Tempestade Severa")
end

-- Buffer 2D do mapa com flush por trechos da mesma cor
local function criarBuffer(w, h, fg, bg)
  local ch, fgs, bgs = {}, {}, {}
  local total = w * h
  for i = 1, total do
    ch[i] = " "
    fgs[i] = fg
    bgs[i] = bg
  end
  return { w = w, h = h, ch = ch, fg = fgs, bg = bgs }
end

local function bufSet(buf, x, y, c, fg, bg)
  if x < 0 or x >= buf.w or y < 0 or y >= buf.h then return end
  local idx = y * buf.w + x + 1
  buf.ch[idx] = c
  if fg then buf.fg[idx] = fg end
  if bg then buf.bg[idx] = bg end
end

local function bufText(buf, x, y, txt, fg, bg)
  if y < 0 or y >= buf.h then return end
  for i = 1, #txt do
    local px = x + i - 1
    if px >= 0 and px < buf.w then
      local idx = y * buf.w + px + 1
      buf.ch[idx] = string.sub(txt, i, i)
      if fg then buf.fg[idx] = fg end
      if bg then buf.bg[idx] = bg end
    end
  end
end

local function bufFlush(buf, nitro, ox, oy)
  local w, h = buf.w, buf.h
  for y = 0, h - 1 do
    local rowOff = y * w
    local x = 0
    while x < w do
      local idx = rowOff + x + 1
      local fg, bg = buf.fg[idx], buf.bg[idx]
      local run = { buf.ch[idx] }
      local x2 = x + 1
      while x2 < w do
        local idx2 = rowOff + x2 + 1
        if buf.fg[idx2] ~= fg or buf.bg[idx2] ~= bg then break end
        run[#run + 1] = buf.ch[idx2]
        x2 = x2 + 1
      end
      nitro.put(ox + x, oy + y, table.concat(run), fg, bg)
      x = x2
    end
  end
end

local function bufElipse(buf, cx, cy, rx, ry, cor, ch, fg)
  local x0 = clamp(cx - rx, 0, buf.w - 1)
  local y0 = clamp(cy - ry, 0, buf.h - 1)
  local x1 = clamp(cx + rx, 0, buf.w - 1)
  local y1 = clamp(cy + ry, 0, buf.h - 1)
  local g = ch or " "
  local corFg = fg or PALETA.text
  for py = y0, y1 do
    local dy = (py - cy) / (ry + 0.4)
    for px = x0, x1 do
      local dx = (px - cx) / (rx + 0.4)
      if (dx * dx + dy * dy) <= 1.0 then
        bufSet(buf, px, py, g, corFg, cor)
      end
    end
  end
end

local function bufAnel(buf, cx, cy, rx, ry, cor, ch)
  local passos = math.max(16, (rx + ry) * 2)
  local g = ch or "."
  for i = 0, passos - 1 do
    local ang = (i / passos) * math.pi * 2
    local px = math.floor(cx + math.cos(ang) * rx + 0.5)
    local py = math.floor(cy + math.sin(ang) * ry + 0.5)
    bufSet(buf, px, py, g, cor, PALETA.mapBg)
  end
end

local function bufLinha(buf, x0, y0, x1, y1, cor)
  local dx = x1 - x0
  local dy = y1 - y0
  local passos = math.max(math.abs(dx), math.abs(dy))
  if passos == 0 then
    bufSet(buf, x0, y0, " ", PALETA.text, cor)
    return
  end
  for s = 0, passos do
    local px = math.floor(x0 + (dx * s) / passos + 0.5)
    local py = math.floor(y0 + (dy * s) / passos + 0.5)
    bufSet(buf, px, py, " ", PALETA.text, cor)
  end
end

local function desenharCamada(buf, tx, ty, alerta, camada)
  if camada == "alert" then return end

  if camada == "ref" then
    if alerta == "emerg" then
      bufElipse(buf, tx, ty, 6, 3, PALETA.rainLow)
      bufElipse(buf, tx, ty, 4, 2, PALETA.rainMed)
      bufElipse(buf, tx, ty, 3, 2, PALETA.rainHi)
      bufElipse(buf, tx, ty, 2, 1, PALETA.rainSev)
      bufElipse(buf, tx, ty, 1, 1, PALETA.rainCore)
      bufSet(buf, tx, ty, " ", PALETA.text, PALETA.hail)
    elseif alerta == "warn" then
      bufElipse(buf, tx, ty, 5, 3, PALETA.rainLow)
      bufElipse(buf, tx, ty, 3, 2, PALETA.rainMed)
      bufElipse(buf, tx, ty, 2, 1, PALETA.rainHi)
      bufSet(buf, tx, ty, " ", PALETA.text, PALETA.rainCore)
    elseif alerta == "watch" then
      bufElipse(buf, tx, ty, 4, 2, PALETA.rainLow)
      bufElipse(buf, tx, ty, 2, 1, PALETA.rainMed)
      bufSet(buf, tx, ty, " ", PALETA.text, PALETA.rainHi)
    else
      bufElipse(buf, tx + 2, ty + 1, 2, 1, 0x0E2F2A, ".", 0x1E6B5A)
    end
  elseif camada == "vel" then
    if alerta == "emerg" or alerta == "warn" then
      bufElipse(buf, tx - 2, ty, 2, 1, PALETA.velIn)
      bufElipse(buf, tx + 2, ty, 2, 1, PALETA.velOut)
      bufSet(buf, tx - 1, ty, "<", PALETA.bg, PALETA.velInHi)
      bufSet(buf, tx + 1, ty, ">", PALETA.bg, PALETA.velOutHi)
    elseif alerta == "watch" then
      bufElipse(buf, tx - 1, ty, 1, 1, 0x165B43)
      bufElipse(buf, tx + 1, ty, 1, 1, 0x6E272B)
    else
      bufElipse(buf, tx, ty, 1, 1, 0x1A2E40)
    end
  elseif camada == "det" then
    if alerta == "emerg" or alerta == "warn" then
      bufElipse(buf, tx, ty, 4, 2, PALETA.ccNorm)
      bufElipse(buf, tx + 1, ty, 2, 1, PALETA.ccLow)
      bufSet(buf, tx + 1, ty, "#", PALETA.ccDebris, PALETA.ccLow)
      if alerta == "emerg" then
        bufSet(buf, tx + 2, ty, "!", PALETA.text, PALETA.emerg)
      end
    elseif alerta == "watch" then
      bufElipse(buf, tx, ty, 3, 2, PALETA.ccNorm)
      bufSet(buf, tx, ty, "*", PALETA.ccLow, PALETA.ccNorm)
    end
  end
end

local function desenharMapa(self, nitro, ox, mapY, mapW, mapH, camadaAtual)
  local buf = criarBuffer(mapW, mapH, PALETA.gridFg, PALETA.mapBg)

  local cx = math.floor(mapW / 2)
  local cy = math.floor(mapH / 2)
  if #self.ordemTorres > 0 then
    local t0 = self.torres[self.ordemTorres[1]]
    if t0 then
      cx = clamp(t0.x, 2, mapW - 3)
      cy = clamp(t0.y, 2, mapH - 3)
    end
  end

  for gy = 0, mapH - 1 do
    local isRow = (gy > 0 and gy % 4 == 0)
    for gx = 0, mapW - 1 do
      local isCol = (gx > 0 and gx % 8 == 0)
      if isRow and isCol then
        bufSet(buf, gx, gy, "+", PALETA.gridFg, PALETA.mapBg)
      elseif isRow and gx % 2 == 0 then
        bufSet(buf, gx, gy, "-", PALETA.gridFg, PALETA.mapBg)
      elseif isCol and gy % 2 == 0 then
        bufSet(buf, gx, gy, "|", PALETA.gridFg, PALETA.mapBg)
      end
    end
  end

  for gx = 0, mapW - 1, 3 do
    bufSet(buf, gx, cy, ".", PALETA.gridDot, PALETA.mapBg)
  end
  for gy = 0, mapH - 1, 2 do
    bufSet(buf, cx, gy, ".", PALETA.gridDot, PALETA.mapBg)
  end

  local maxR = math.min(math.floor(mapW / 2) - 1, mapH - 1)
  if maxR >= 5 then
    bufAnel(buf, cx, cy, math.floor(maxR * 0.5), math.max(2, math.floor(maxR * 0.28)), PALETA.gridDot, ".")
    bufAnel(buf, cx, cy, math.floor(maxR * 0.9), math.max(3, math.floor(maxR * 0.5)), PALETA.gridDot, ".")
  end

  local ang = ((self.beamStep - 1) % 8) * (math.pi / 4)
  for r = 1, maxR do
    local px = math.floor(cx + math.cos(ang) * r + 0.5)
    local py = math.floor(cy + math.sin(ang) * (r * 0.55) + 0.5)
    bufSet(buf, px, py, "*", (r > maxR - 2) and PALETA.beamHi or PALETA.beam, PALETA.mapBg)
  end

  for i = 1, #self.ordemTorres do
    local t = self.torres[self.ordemTorres[i]]
    if t then
      desenharCamada(buf, clamp(t.x, 1, mapW - 2), clamp(t.y, 1, mapH - 2), t.alerta, camadaAtual)
    end
  end

  for i = 1, #self.polis do
    local p = self.polis[i]
    local pts = p.pts
    for j = 1, #pts do
      local a = pts[j]
      local b = pts[(j % #pts) + 1]
      bufLinha(buf,
        clamp(a[1], 0, mapW - 1), clamp(a[2], 0, mapH - 1),
        clamp(b[1], 0, mapW - 1), clamp(b[2], 0, mapH - 1),
        p.cor)
    end
    for j = 1, #pts do
      bufSet(buf, clamp(pts[j][1], 0, mapW - 1), clamp(pts[j][2], 0, mapH - 1), "+", PALETA.bg, p.cor)
    end
    local lx = clamp(pts[1][1], 0, math.max(0, mapW - 5))
    local ly = clamp(pts[1][2] - 1, 0, mapH - 1)
    bufText(buf, lx, ly, " " .. string.sub(p.id, 1, 3) .. " ", PALETA.bg, p.cor)
  end

  for i = 1, #self.ordemTorres do
    local t = self.torres[self.ordemTorres[i]]
    if t then
      local tx = clamp(t.x, 1, mapW - 2)
      local ty = clamp(t.y, 1, mapH - 2)
      local corT = corDe(t.cor, corAlerta(t.alerta, nil))
      bufText(buf, tx, ty, "[]", PALETA.bg, corT)
      local nomeCurto = string.sub(t.nome, 1, 14)
      if tx + 3 + #nomeCurto < mapW then
        bufText(buf, tx + 3, ty, nomeCurto, PALETA.text, PALETA.bg)
      elseif tx - #nomeCurto - 1 >= 0 then
        bufText(buf, tx - #nomeCurto - 1, ty, nomeCurto, PALETA.text, PALETA.bg)
      end
    end
  end

  if mapW >= 24 and mapH >= 8 then
    bufText(buf, math.floor(mapW / 2), 0, "N", PALETA.accent, PALETA.mapBg)
    bufText(buf, math.floor(mapW / 2), mapH - 1, "S", PALETA.muted, PALETA.mapBg)
    bufText(buf, 1, math.floor(mapH / 2), "O", PALETA.muted, PALETA.mapBg)
    bufText(buf, mapW - 2, math.floor(mapH / 2), "L", PALETA.muted, PALETA.mapBg)
    bufText(buf, 1, mapH - 1, "0--25--50km", PALETA.dim, PALETA.mapBg)
  end

  if #self.ordemTorres == 0 and #self.polis == 0 then
    local msg = " SEM SINAL - [T] Carregar Demo "
    local mx = math.max(1, math.floor((mapW - #msg) / 2))
    bufText(buf, mx, math.floor(mapH / 2), msg, PALETA.accent, PALETA.panelBg)
  end

  bufFlush(buf, nitro, ox, mapY)
end

local function desenharSidebar(self, nitro, sx, sy, sw, sh, camadaAtual)
  nitro.rect(sx, sy, sw, sh, PALETA.sideBg)
  for row = 0, sh - 1 do
    nitro.put(sx, sy + row, "|", PALETA.sep, PALETA.sideBg)
  end

  local cx = sx + 2
  local innerW = math.max(1, sw - 3)
  local y = sy

  nitro.rect(sx + 1, y, sw - 1, 1, PALETA.panelBg)
  nitro.put(cx, y, string.sub("ESCALA " .. NOMES_CURTOS[camadaAtual], 1, innerW), PALETA.accent, PALETA.panelBg)
  y = y + 1

  local leg = LEGENDA[camadaAtual] or LEGENDA.ref
  for i = 1, #leg do
    if y >= sy + sh - 2 then break end
    local item = leg[i]
    nitro.put(cx, y, "  ", PALETA.text, item[1])
    local txt = " " .. item[2] .. " " .. item[3]
    nitro.put(cx + 2, y, string.sub(txt, 1, math.max(1, innerW - 2)), PALETA.text, PALETA.sideBg)
    y = y + 1
  end

  if y < sy + sh then
    nitro.put(cx, y, string.rep("-", innerW), PALETA.sep, PALETA.sideBg)
    y = y + 1
  end

  if y < sy + sh then
    local resumo = string.format("T:%d/%d  P:%d/%d", #self.ordemTorres, MAX_TORRES, #self.polis, MAX_POLIS)
    nitro.put(cx, y, string.sub(resumo, 1, innerW), PALETA.text, PALETA.sideBg)
    y = y + 1
  end

  if y < sy + sh - 1 then
    nitro.rect(sx + 1, y, sw - 1, 1, PALETA.panelBg)
    nitro.put(cx, y, string.sub("EVENTOS", 1, innerW), PALETA.accent, PALETA.panelBg)
    y = y + 1
    for i = 1, #self.hist do
      if y >= sy + sh then break end
      local ev = self.hist[i]
      local corEv = PALETA.dim
      if ev.nivel == "emerg" then corEv = PALETA.emerg
      elseif ev.nivel == "warn" then corEv = PALETA.warn
      elseif ev.nivel == "watch" then corEv = PALETA.watch end
      nitro.put(cx, y, "*", corEv, PALETA.sideBg)
      nitro.put(cx + 2, y, string.sub(ev.txt, 1, math.max(1, innerW - 2)), (i == 1) and PALETA.text or PALETA.dim, PALETA.sideBg)
      y = y + 1
    end
  end
end

local function desenharLista(self, nitro, ox, mapY, w, mapH)
  nitro.rect(ox, mapY, w, mapH, PALETA.mapBg)
  nitro.rect(ox, mapY, w, 1, PALETA.panelBg)
  nitro.put(ox, mapY, string.sub(" STATUS  | TORRE           | POS   | MENSAGEM", 1, w), PALETA.accent, PALETA.panelBg)

  local linha = mapY + 1
  if #self.ordemTorres == 0 then
    nitro.put(ox + 2, linha + 1, "Nenhuma torre conectada. Pressione [T] para demo.", PALETA.dim, PALETA.mapBg)
    return
  end

  for i = 1, #self.ordemTorres do
    if linha >= mapY + mapH - 4 then break end
    local t = self.torres[self.ordemTorres[i]]
    if t then
      local rowBg = (i % 2 == 0) and PALETA.rowAlt or PALETA.mapBg
      nitro.rect(ox, linha, w, 1, rowBg)
      local corT = corDe(t.cor, corAlerta(t.alerta, nil))
      nitro.put(ox + 1, linha, string.format(" %-5s ", labelAlerta(t.alerta)), PALETA.bg, corT)
      nitro.put(ox + 9, linha, "|", PALETA.sep, rowBg)
      nitro.put(ox + 11, linha, string.sub(t.nome, 1, 15), PALETA.text, rowBg)
      nitro.put(ox + 27, linha, "|", PALETA.sep, rowBg)
      nitro.put(ox + 29, linha, string.format("%2d,%-2d", t.x, t.y), PALETA.dim, rowBg)
      nitro.put(ox + 35, linha, "|", PALETA.sep, rowBg)
      nitro.put(ox + 37, linha, string.sub(t.msg, 1, math.max(1, w - 38)), PALETA.text, rowBg)
      linha = linha + 1
    end
  end

  if linha + 2 < mapY + mapH then
    linha = linha + 1
    nitro.rect(ox, linha, w, 1, PALETA.panelBg)
    nitro.put(ox + 1, linha, string.format("POLIGONOS ATIVOS (%d/%d)", #self.polis, MAX_POLIS), PALETA.accent, PALETA.panelBg)
    linha = linha + 1
    for i = 1, #self.polis do
      if linha >= mapY + mapH then break end
      local p = self.polis[i]
      local rowBg = (i % 2 == 0) and PALETA.rowAlt or PALETA.mapBg
      nitro.rect(ox, linha, w, 1, rowBg)
      nitro.put(ox + 1, linha, "  ", PALETA.text, p.cor)
      local desc = string.format(" %s %s (%dv) - %s", p.id, p.torre, #p.pts, p.msg)
      nitro.put(ox + 3, linha, string.sub(desc, 1, math.max(1, w - 4)), PALETA.text, rowBg)
      linha = linha + 1
    end
  end
end

local app = {
  title = "Radar Meteorologico",
  w = 96,
  h = 28,
}

app.body = function(self, nitro)
  ensureState(self)
  self._nitro = nitro
  abrirPortas(self, nitro, false)
  pollRede(self, nitro)

  local ox = numSeguro(self.x, 0)
  local oy = numSeguro(self.y, 0)
  local w = math.max(24, numSeguro(self.w, 96))
  local h = math.max(10, numSeguro(self.h, 28))
  local camadaAtual = CAMADAS[self.camIdx]

  -- 1. Faixa superior
  local isAlert = (self.bannerAlerta ~= "ok")
  local corTopo = isAlert and self.bannerCor or PALETA.panelBg
  local corBadge = isAlert and self.bannerCor or PALETA.ok

  nitro.rect(ox, oy, w, 1, corTopo)
  nitro.rect(ox, oy + 1, w, 1, PALETA.border)

  local badge = " " .. labelAlerta(self.bannerAlerta) .. " "
  nitro.put(ox + 1, oy, badge, PALETA.bg, corBadge)

  local btnMapa = self.semMapa and "[LISTA]" or "[MAPA] "
  local rightX = ox + w - #btnMapa - 1
  nitro.put(rightX, oy, btnMapa, PALETA.text, PALETA.tabBg)

  local msgX = ox + #badge + 2
  local maxTop = math.max(1, rightX - msgX - 1)
  nitro.put(msgX, oy, string.sub(self.bannerTexto, 1, maxTop), isAlert and PALETA.bg or PALETA.text, corTopo)

  -- 1b. Abas de camada clicaveis
  self.tabHits = {}
  local tx = ox + 1
  for i = 1, #CAMADAS do
    local cid = CAMADAS[i]
    local lbl = " " .. NOMES_CURTOS[cid] .. " "
    if tx + #lbl < ox + w - 1 then
      local active = (i == self.camIdx)
      nitro.put(tx, oy + 1, lbl, active and PALETA.bg or PALETA.dim, active and PALETA.tabAct or PALETA.tabBg)
      self.tabHits[#self.tabHits + 1] = { idx = i, x0 = tx - ox, x1 = tx - ox + #lbl - 1 }
      tx = tx + #lbl + 1
    end
  end

  local dirTxt = string.format("%s | ANG:%d ", NOMES_CAMADA[camadaAtual], ((self.beamStep - 1) % 8) * 45)
  if tx + 2 + #dirTxt <= ox + w then
    nitro.put(ox + w - #dirTxt, oy + 1, dirTxt, PALETA.dim, PALETA.border)
  end

  -- 2. Area central
  local mapaY = oy + 2
  local mapaH = math.max(4, h - 4)

  if not self.semMapa then
    local sideW = 0
    if w >= 80 then
      sideW = 28
    elseif w >= 52 then
      sideW = 19
    end
    local mapW = w - sideW
    desenharMapa(self, nitro, ox, mapaY, mapW, mapaH, camadaAtual)
    if sideW > 0 then
      desenharSidebar(self, nitro, ox + mapW, mapaY, sideW, mapaH, camadaAtual)
    end
  else
    desenharLista(self, nitro, ox, mapaY, w, mapaH)
  end

  -- 3. Rodape
  local rodY = oy + h - 2
  nitro.rect(ox, rodY, w, 1, PALETA.border)
  nitro.rect(ox, rodY + 1, w, 1, PALETA.barBg)

  local selTxt = string.format(" PORTA:%d (%s) | MODO:%s | TORRES:%d/%d",
    PORTA, statusPorta(self), self.semMapa and "TABELA" or "RADAR", #self.ordemTorres, MAX_TORRES)
  nitro.put(ox, rodY, string.sub(selTxt, 1, w), PALETA.dim, PALETA.border)

  nitro.put(ox + 1, rodY + 1, formatHora(nitro), PALETA.text, PALETA.barBg)
  local rxTxt = string.format("RX:%d", self.rxCount)
  nitro.put(ox + 10, rodY + 1, rxTxt, (self.rxCount > 0) and PALETA.ok or PALETA.dim, PALETA.barBg)

  local atalhos = "[M]Mapa [C]Cam [R]Ang [P]Porta [T]Demo"
  if ox + w - #atalhos - 1 > ox + 11 + #rxTxt then
    nitro.put(ox + w - #atalhos - 1, rodY + 1, atalhos, PALETA.muted, PALETA.barBg)
  end
end

app.onKey = function(self, char, code, nitro)
  ensureState(self)
  self._nitro = nitro or self._nitro
  local k = normKey(char)
  if k == 109 or k == 77 then
    self.semMapa = not self.semMapa
  elseif k == 99 or k == 67 then
    self.camIdx = (self.camIdx % #CAMADAS) + 1
  elseif k == 114 or k == 82 then
    self.beamStep = (self.beamStep % 8) + 1
  elseif k == 112 or k == 80 then
    abrirPortas(self, self._nitro, true)
  elseif k == 116 or k == 84 then
    injetarDemo(self, self._nitro)
  end
end

app.onTouch = function(self, x, y, nitro)
  ensureState(self)
  self._nitro = nitro or self._nitro
  local ox = numSeguro(self.x, 0)
  local oy = numSeguro(self.y, 0)
  local w = math.max(24, numSeguro(self.w, 96))
  local h = math.max(10, numSeguro(self.h, 28))
  local relX = numSeguro(x, ox) - ox
  local relY = numSeguro(y, oy) - oy

  if relY == 0 and relX >= w - 9 then
    self.semMapa = not self.semMapa
  elseif relY == 1 then
    for i = 1, #self.tabHits do
      local tab = self.tabHits[i]
      if relX >= tab.x0 and relX <= tab.x1 then
        self.camIdx = tab.idx
        return
      end
    end
    self.camIdx = (self.camIdx % #CAMADAS) + 1
  elseif relY >= h - 2 then
    self.camIdx = (self.camIdx % #CAMADAS) + 1
  end
end

app.onModem = function(self, ...)
  ensureState(self)
  local msg = extrairPacote(...)
  if msg then
    processarPacote(self, self._nitro, msg)
  end
end

app.commands = {
  status = function(self)
    ensureState(self)
    return string.format("Radar porta %d (%s) | Torres: %d | Poligonos: %d | RX: %d",
      PORTA, statusPorta(self), #self.ordemTorres, #self.polis, self.rxCount)
  end,
  ingest = function(self, nitro, pacote)
    ensureState(self)
    return processarPacote(self, nitro, pacote)
  end,
}

return app
