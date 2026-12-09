-- name: Drive Cliente
-- desc: Baixa e envia arquivos para o Drive Nitro
-- ver: 2.0
-- Limites: Rede local (sem fio ou cabo). Requer servidor Drive Nitro ativo.
-- Aceita respostas apenas do servidor configurado. Senha em texto puro.

local IDLE_LIMIT = 30   -- 3.0 s sem resposta (0.1 s por volta)
local PORTA = 5010

-- Paleta Google Drive (Material 3 Light)
local PAL = {
  bg      = 0xF8FAFD,
  surface = 0xFFFFFF,
  header  = 0xFFFFFF,
  border  = 0xDCE1E8,
  chipBg  = 0xEDF2FA,
  selBg   = 0xC2E7FF,
  selFg   = 0x001D35,
  blue    = 0x1A73E8,
  green   = 0x188038,
  yellow  = 0xF9AB00,
  red     = 0xD93025,
  text    = 0x1F1F1F,
  dim     = 0x5F6368,
  rowAlt  = 0xF4F7FC,
  logBg   = 0xF1F3F4,
  white   = 0xFFFFFF,
}

local function splitPipe(str)
  local out = {}
  local pos = 1
  while true do
    local p = string.find(str, "|", pos, true)
    if not p then
      out[#out + 1] = string.sub(str, pos)
      break
    end
    out[#out + 1] = string.sub(str, pos, p - 1)
    pos = p + 1
  end
  return out
end

local function sanitizePcName(s)
  if type(s) ~= "string" then return "" end
  local out = {}
  for i = 1, #s do
    local b = string.byte(s, i)
    local isAlphaNum = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
    if isAlphaNum or b == 95 or b == 45 then
      out[#out + 1] = string.char(b)
    end
  end
  return table.concat(out)
end

local function normalizeDownloadPath(name)
  if type(name) ~= "string" then return nil end
  local clean = name:gsub("^/+", "")
  clean = clean:gsub("%.%.%/", "")
  clean = clean:gsub("^download/", "")
  clean = clean:gsub("^Download/", "")
  if clean == "" or string.find(clean, "..", 1, true) then
    return nil
  end
  return "/Download/" .. clean, clean
end

local function formatBytes(b)
  local n = tonumber(b) or 0
  if n >= 1024 then
    return string.format("%.1f KB", n / 1024)
  end
  return tostring(n) .. " B"
end

local function fileBadge(name)
  local ext = tostring(name or ""):match("%.([%w]+)$")
  ext = ext and ext:lower() or ""
  if ext == "lua" then return "◈", PAL.blue, "Lua"
  elseif ext == "txt" or ext == "md" or ext == "log" then return "≡", PAL.green, "Texto"
  elseif ext == "cfg" or ext == "json" then return "⚙", PAL.yellow, "Config"
  end
  return "▫", PAL.dim, (ext ~= "" and ext:upper() or "Arq")
end

local function makeNet(nitro)
  local api = { kind = "sem placa", portOpen = false }

  api.openPort = function(port)
    if nitro.net and type(nitro.net.card) == "function" then
      local okC, hasW = pcall(nitro.net.card)
      if okC and hasW and type(nitro.net.door) == "function" then
        local pOk, okD, motivo = pcall(nitro.net.door, port)
        if pOk and okD then
          api.kind = "sem fio"
          api.portOpen = true
          api._sendFn = nitro.net.sendDoor
          return true
        end
        api.lastErr = motivo or "porta recusada"
      end
    end
    if nitro.wired and type(nitro.wired.card) == "function" then
      local okC, hasWd = pcall(nitro.wired.card)
      if okC and hasWd and type(nitro.wired.door) == "function" then
        local pOk, okD, motivo = pcall(nitro.wired.door, port)
        if pOk and okD then
          api.kind = "com fio"
          api.portOpen = true
          api._sendFn = nitro.wired.send
          return true
        end
        api.lastErr = motivo or "porta recusada"
      end
    end
    api.portOpen = false
    return false, api.lastErr or "sem placa de rede"
  end

  api.send = function(addr, port, msg)
    if not api.portOpen or type(api._sendFn) ~= "function" then
      return false, "porta fechada"
    end
    local pOk, okS, motivo = pcall(api._sendFn, addr, port, msg)
    if not pOk then return false, "erro interno" end
    return okS and true or false, motivo
  end

  return api
end

local function addBtn(btns, nitro, x, y, w, label, fg, bg, action)
  nitro.rect(x, y, w, 1, bg)
  nitro.put(x + 1, y, label, fg, bg, math.max(1, w - 2))
  btns[#btns + 1] = { x = x, y = y, w = w, action = action }
end

return {
  title = "Google Drive",
  w = 78,
  h = 24,

  _init = function(self, nitro)
    if self._inited then return end
    self._inited = true
    self.srvAddr = ""
    self.pcName = "NitroPC"
    self.password = ""
    self.files = {}
    self.selected = 1
    self.scroll = 0
    self.logs = {}
    self.busy = false
    self.busyLabel = ""
    self.promptMode = nil
    self.promptBuf = ""
    self.netApi = makeNet(nitro)

    if type(nitro.mkdir) == "function" then
      pcall(nitro.mkdir, "/Download")
    end
    local okP, errP = self.netApi.openPort(PORTA)
    if okP then
      self:_log("Conectado (" .. self.netApi.kind .. ":" .. PORTA .. ")")
    else
      self:_log("Rede: " .. tostring(errP or "offline"))
    end
  end,

  _log = function(self, txt)
    self.logs[#self.logs + 1] = tostring(txt)
    if #self.logs > 40 then
      table.remove(self.logs, 1)
    end
  end,

  _sendToServer = function(self, msg)
    if not self.srvAddr or self.srvAddr == "" then
      self:_log("Defina o Servidor primeiro")
      return false
    end
    if not self.netApi or not self.netApi.portOpen then
      local okP = self.netApi and self.netApi.openPort(PORTA)
      if not okP then
        self:_log("Erro: porta " .. PORTA .. " fechada")
        return false
      end
    end
    local ok, motivo = self.netApi.send(self.srvAddr, PORTA, msg)
    if not ok then
      self:_log("Erro envio: " .. tostring(motivo or "falha"))
      return false
    end
    return true
  end,

  _waitReply = function(self, nitro, matchFn)
    local idle = 0
    while idle < IDLE_LIMIT do
      local ev, _, remote, port, _, msg = nitro.pull(0.1)
      if ev == "modem_message" and remote == self.srvAddr and port == PORTA and type(msg) == "string" then
        idle = 0
        local parts = splitPipe(msg)
        if parts[1] == "ERR" then
          return nil, parts[2] or "erro do servidor"
        end
        if matchFn(parts) then
          return parts, msg
        end
      else
        idle = idle + 1
      end
    end
    return nil, "tempo esgotado"
  end,

  _doAuth = function(self, nitro)
    local pc = sanitizePcName(self.pcName)
    if pc == "" then pc = "NitroPC" end
    self.pcName = pc
    if not self:_sendToServer("AUTH|" .. pc .. "|" .. self.password) then
      return false
    end
    local res, err = self:_waitReply(nitro, function(p)
      return p[1] == "OK" and p[2] == "autenticado"
    end)
    if not res then
      self:_log("Auth falhou: " .. tostring(err))
      return false
    end
    self:_log("Autenticado: " .. pc)
    return true
  end,

  _doList = function(self, nitro)
    if self.busy then self:_log("Aguarde..."); return end
    if not self.srvAddr or self.srvAddr == "" then
      self:_log("Defina o Servidor primeiro")
      return
    end
    self.busy = true
    self.busyLabel = "Sincronizando..."
    if not self:_doAuth(nitro) then
      self.busy = false; self.busyLabel = ""; return
    end
    if not self:_sendToServer("LIST|") then
      self.busy = false; self.busyLabel = ""; return
    end

    local tempList = {}
    local gotEnd = false
    local errMsg = "tempo esgotado"
    local idle = 0
    while idle < IDLE_LIMIT do
      local ev, _, remote, port, _, msg = nitro.pull(0.1)
      if ev == "modem_message" and remote == self.srvAddr and port == PORTA and type(msg) == "string" then
        idle = 0
        local p = splitPipe(msg)
        if p[1] == "LISTR" then
          local name = p[3] or ""
          if name ~= "" then
            tempList[#tempList + 1] = { name = name, size = tonumber(p[4]) or 0 }
          end
        elseif p[1] == "LISTEND" then
          gotEnd = true
          break
        elseif p[1] == "ERR" then
          errMsg = p[2] or "erro ao listar"
          break
        end
      else
        idle = idle + 1
      end
    end

    self.busy = false
    self.busyLabel = ""
    if gotEnd then
      self.files = tempList
      self.selected = 1
      self.scroll = 0
      self:_log("Meu Drive: " .. tostring(#self.files) .. " arquivo(s)")
    else
      self:_log("Listar: " .. errMsg)
    end
  end,

  _doDownload = function(self, nitro)
    if self.busy then self:_log("Aguarde..."); return end
    local item = self.files[self.selected]
    if not item then self:_log("Selecione um arquivo"); return end
    local fullPath, cleanName = normalizeDownloadPath(item.name)
    if not fullPath then self:_log("Nome invalido"); return end

    self.busy = true
    self.busyLabel = "Baixando..."
    if not self:_doAuth(nitro) then
      self.busy = false; self.busyLabel = ""; return
    end
    if not self:_sendToServer("GET|" .. cleanName) then
      self.busy = false; self.busyLabel = ""; return
    end

    local chunks = {}
    local expectedParts = nil
    local finished = false
    local errMsg = "tempo esgotado"
    local idle = 0
    while idle < IDLE_LIMIT do
      local ev, _, remote, port, _, msg = nitro.pull(0.1)
      if ev == "modem_message" and remote == self.srvAddr and port == PORTA and type(msg) == "string" then
        idle = 0
        local p = splitPipe(msg)
        if p[1] == "FILE" and p[2] == cleanName then
          expectedParts = tonumber(p[4])
        elseif p[1] == "CHUNK" then
          local idx = tonumber(p[2])
          if idx then chunks[idx] = table.concat(p, "|", 3) end
        elseif p[1] == "END" then
          finished = true
          break
        elseif p[1] == "ERR" then
          errMsg = p[2] or "erro no download"
          break
        end
      else
        idle = idle + 1
      end
    end

    self.busy = false
    self.busyLabel = ""
    if not finished then
      self:_log("Falha download: " .. errMsg)
      return
    end

    local maxIdx = math.max(#chunks, expectedParts or 0)
    local assembled = {}
    for i = 1, maxIdx do assembled[#assembled + 1] = chunks[i] or "" end
    local content = table.concat(assembled)

    if type(nitro.writeFile) == "function" then
      local ok, wErr = pcall(nitro.writeFile, fullPath, content)
      if ok and wErr ~= false then
        self:_log("Salvo: " .. cleanName .. " (" .. formatBytes(#content) .. ")")
      else
        self:_log("Erro ao salvar " .. cleanName)
      end
    end
  end,

  _doUpload = function(self, nitro, rawName)
    if self.busy then self:_log("Aguarde..."); return end
    local fullPath, cleanName = normalizeDownloadPath(rawName)
    if not fullPath then self:_log("Nome invalido"); return end
    if type(nitro.readFile) ~= "function" then return end
    local okRead, content = pcall(nitro.readFile, fullPath)
    if not okRead or type(content) ~= "string" then
      self:_log("Nao encontrado em /Download/: " .. cleanName)
      return
    end

    self.busy = true
    self.busyLabel = "Enviando..."
    if not self:_doAuth(nitro) then
      self.busy = false; self.busyLabel = ""; return
    end

    local chunkSize = 1700
    local totalLen = #content
    local parts = {}
    if totalLen == 0 then
      parts[1] = ""
    else
      local pos = 1
      while pos <= totalLen do
        parts[#parts + 1] = string.sub(content, pos, math.min(totalLen, pos + chunkSize - 1))
        pos = pos + chunkSize
      end
    end

    if not self:_sendToServer("PUT|" .. cleanName .. "|" .. tostring(totalLen) .. "|" .. tostring(#parts)) then
      self.busy = false; self.busyLabel = ""; return
    end
    local ready, rErr = self:_waitReply(nitro, function(p)
      return p[1] == "OK" and p[2] == "pronto"
    end)
    if not ready then
      self.busy = false; self.busyLabel = ""
      self:_log("Recusado: " .. tostring(rErr))
      return
    end

    for idx = 1, #parts do
      local chunkMsg = "CHUNK|" .. tostring(idx) .. "|" .. parts[idx]
      local acked = false
      local lastErr = "tempo esgotado"
      for _ = 1, 3 do
        self:_sendToServer(chunkMsg)
        local ack, cErr = self:_waitReply(nitro, function(p)
          return p[1] == "OK" and p[2] == "parte" and tonumber(p[3]) == idx
        end)
        if ack then acked = true; break end
        lastErr = tostring(cErr)
      end
      if not acked then
        self.busy = false; self.busyLabel = ""
        self:_log("Erro parte " .. tostring(idx) .. ": " .. lastErr)
        return
      end
    end

    if not self:_sendToServer("END|" .. cleanName) then
      self.busy = false; self.busyLabel = ""; return
    end
    local saved, sErr = self:_waitReply(nitro, function(p)
      return p[1] == "OK" and p[2] == "salvo"
    end)
    self.busy = false
    self.busyLabel = ""
    if saved then
      self:_log("Enviado: " .. cleanName .. " (" .. formatBytes(totalLen) .. ")")
    else
      self:_log("Erro fim: " .. tostring(sErr))
    end
  end,

  body = function(self, nitro)
    self:_init(nitro)
    local ox, oy = self.x + 1, self.y + 1
    local w = math.max(46, (self.w or 78) - 2)
    local h = math.max(16, (self.h or 24) - 2)
    self._btns = {}
    self._rows = {}

    nitro.rect(ox, oy, w, h, PAL.bg)

    -- Cabecalho Google Drive (linha 1)
    nitro.rect(ox, oy, w, 1, PAL.header)
    nitro.put(ox + 1, oy, "▲", PAL.green, PAL.header, 1)
    nitro.put(ox + 2, oy, "▼", PAL.yellow, PAL.header, 1)
    nitro.put(ox + 3, oy, "▲", PAL.blue, PAL.header, 1)
    nitro.put(ox + 5, oy, "Google Drive", PAL.text, PAL.header, 14)

    local netOk = self.netApi and self.netApi.portOpen
    local netBadge = netOk and ("● Online:" .. PORTA) or "○ Offline"
    local netCor = netOk and PAL.green or PAL.red
    if self.busy then
      netBadge = "◌ " .. self.busyLabel
      netCor = PAL.blue
    end

    local bxRight = ox + w - 1
    local sendTxt = "+ Enviar"
    local sendW = #sendTxt + 2
    addBtn(self._btns, nitro, bxRight - sendW, oy, sendW, sendTxt, PAL.white, PAL.blue, "put")

    local listTxt = "↻ Atualizar"
    local listW = #listTxt + 2
    addBtn(self._btns, nitro, bxRight - sendW - listW - 1, oy, listW, listTxt, PAL.text, PAL.chipBg, "list")

    local badgeX = bxRight - sendW - listW - #netBadge - 3
    if badgeX > ox + 20 then
      nitro.put(badgeX, oy, netBadge, netCor, PAL.header, #netBadge)
    end

    -- Barra de conexao / chips (linha 2)
    nitro.rect(ox, oy + 1, w, 1, PAL.bg)
    local srvDisp = (self.srvAddr ~= "") and string.sub(self.srvAddr, 1, 12) or "definir"
    local passDisp = (self.password ~= "") and string.rep("*", math.min(6, #self.password)) or "vazia"
    local cx = ox + 1
    local c1 = "Servidor: " .. srvDisp
    addBtn(self._btns, nitro, cx, oy + 1, #c1 + 2, c1,
      self.promptMode == "srv" and PAL.white or PAL.text,
      self.promptMode == "srv" and PAL.blue or PAL.chipBg, "srv")
    cx = cx + #c1 + 3

    local c2 = "PC: " .. self.pcName
    addBtn(self._btns, nitro, cx, oy + 1, #c2 + 2, c2,
      self.promptMode == "pc" and PAL.white or PAL.text,
      self.promptMode == "pc" and PAL.blue or PAL.chipBg, "pc")
    cx = cx + #c2 + 3

    local c3 = "Senha: " .. passDisp
    addBtn(self._btns, nitro, cx, oy + 1, #c3 + 2, c3,
      self.promptMode == "pass" and PAL.white or PAL.text,
      self.promptMode == "pass" and PAL.blue or PAL.chipBg, "pass")
    cx = cx + #c3 + 3

    local dlTxt = "↓ Baixar"
    if cx + #dlTxt + 2 <= ox + w - 1 then
      addBtn(self._btns, nitro, ox + w - #dlTxt - 3, oy + 1, #dlTxt + 2, dlTxt, PAL.blue, PAL.selBg, "get")
    end

    -- Area principal (2 colunas)
    local mainY = oy + 3
    local mainH = math.max(8, h - 6)
    local listW2 = math.floor((w - 3) * 0.62)
    local sideW = (w - 3) - listW2
    local listX = ox + 1
    local sideX = listX + listW2 + 1

    -- Painel esquerdo: Meu Drive
    nitro.rect(listX, mainY, listW2, mainH, PAL.surface)
    nitro.rect(listX, mainY, listW2, 1, PAL.border)
    nitro.put(listX + 1, mainY, "Meu Drive (" .. tostring(#self.files) .. ")", PAL.text, PAL.border, 20)
    if listW2 >= 36 then
      nitro.put(listX + listW2 - 16, mainY, "Tamanho   Tipo", PAL.dim, PAL.border, 15)
    end

    local visRows = mainH - 1
    if #self.files == 0 then
      nitro.put(listX + 2, mainY + 2, "Nenhum arquivo listado.", PAL.dim, PAL.surface, listW2 - 4)
      nitro.put(listX + 2, mainY + 3, "Defina o Servidor e clique em Atualizar.", PAL.blue, PAL.surface, listW2 - 4)
    else
      if self.selected < 1 then self.selected = 1 end
      if self.selected > #self.files then self.selected = #self.files end
      if self.selected <= self.scroll then
        self.scroll = math.max(0, self.selected - 1)
      elseif self.selected > self.scroll + visRows then
        self.scroll = self.selected - visRows
      end

      for i = 1, visRows do
        local idx = self.scroll + i
        local ry = mainY + i
        local f = self.files[idx]
        local isSel = (idx == self.selected)
        local rBg = isSel and PAL.selBg or ((i % 2 == 0) and PAL.rowAlt or PAL.surface)
        local rFg = isSel and PAL.selFg or PAL.text
        nitro.rect(listX, ry, listW2, 1, rBg)

        if f then
          local ico, icoCor, tipo = fileBadge(f.name)
          nitro.put(listX + 1, ry, ico, isSel and PAL.blue or icoCor, rBg, 1)
          local nameMax = math.max(10, listW2 - 20)
          nitro.put(listX + 3, ry, tostring(f.name), rFg, rBg, nameMax)
          if listW2 >= 36 then
            local sz = formatBytes(f.size)
            nitro.put(listX + listW2 - 16, ry, sz, isSel and PAL.selFg or PAL.dim, rBg, 8)
            nitro.put(listX + listW2 - 6, ry, tipo, isSel and PAL.selFg or PAL.dim, rBg, 5)
          end
          self._rows[#self._rows + 1] = { x = listX, y = ry, w = listW2, idx = idx }
        end
      end
    end

    -- Painel direito: Detalhes + Atividade
    local detH = math.min(5, math.floor(mainH * 0.42))
    nitro.rect(sideX, mainY, sideW, detH, PAL.surface)
    nitro.rect(sideX, mainY, sideW, 1, PAL.border)
    nitro.put(sideX + 1, mainY, "Detalhes", PAL.text, PAL.border, sideW - 2)

    local sel = self.files[self.selected]
    if sel then
      local _, _, tipo = fileBadge(sel.name)
      nitro.put(sideX + 1, mainY + 1, tostring(sel.name), PAL.blue, PAL.surface, sideW - 2)
      if detH >= 3 then
        nitro.put(sideX + 1, mainY + 2, tipo .. " • " .. formatBytes(sel.size), PAL.dim, PAL.surface, sideW - 2)
      end
      if detH >= 4 then
        nitro.put(sideX + 1, mainY + 3, "Destino: /Download/", PAL.dim, PAL.surface, sideW - 2)
      end
    else
      nitro.put(sideX + 1, mainY + 2, "Selecione um arquivo", PAL.dim, PAL.surface, sideW - 2)
    end

    local actY = mainY + detH + 1
    local actH = math.max(3, mainH - detH - 1)
    nitro.rect(sideX, actY, sideW, actH, PAL.logBg)
    nitro.rect(sideX, actY, sideW, 1, PAL.border)
    nitro.put(sideX + 1, actY, "Atividade", PAL.text, PAL.border, sideW - 2)
    local logRows = actH - 1
    local startLog = math.max(1, #self.logs - logRows + 1)
    for i = 0, logRows - 1 do
      local lIdx = startLog + i
      if lIdx <= #self.logs then
        local txt = self.logs[lIdx]
        local cor = (txt:find("Erro", 1, true) or txt:find("falhou", 1, true) or txt:find("Recusado", 1, true))
          and PAL.red or PAL.text
        nitro.put(sideX + 1, actY + 1 + i, txt, cor, PAL.logBg, sideW - 2)
      end
    end

    -- Rodape / Entrada de texto
    local footY = oy + h - 2
    nitro.rect(ox + 1, footY, w - 2, 2, PAL.surface)
    if self.promptMode then
      local label = "Entrada: "
      if self.promptMode == "srv" then label = "Endereco do Servidor (ID): "
      elseif self.promptMode == "pc" then label = "Nome do PC [A-Za-z0-9_-]: "
      elseif self.promptMode == "pass" then label = "Senha do Drive (opcional): "
      elseif self.promptMode == "send" then label = "Arquivo em /Download/ para enviar: "
      end
      nitro.rect(ox + 1, footY, w - 2, 1, PAL.selBg)
      nitro.put(ox + 2, footY, label, PAL.selFg, PAL.selBg, w - 4)
      nitro.put(ox + 2, footY + 1, self.promptBuf .. "_", PAL.blue, PAL.surface, w - 4)
    else
      nitro.put(ox + 2, footY, "Setas: navegar | Enter: baixar | F5: atualizar | Esc: sair", PAL.dim, PAL.surface, w - 4)
      nitro.put(ox + 2, footY + 1, "Pasta local: /Download/   |   Servidor: " .. (self.srvAddr ~= "" and self.srvAddr or "(nao definido)"), PAL.blue, PAL.surface, w - 4)
    end
  end,

  onKey = function(self, char, code, nitro)
    self:_init(nitro)

    if self.promptMode then
      if code == 1 then
        self.promptMode = nil
        self.promptBuf = ""
      elseif code == 28 then
        local mode, val = self.promptMode, self.promptBuf
        self.promptMode, self.promptBuf = nil, ""
        if mode == "srv" then
          self.srvAddr = (val:gsub("%s+", ""))
          self:_log("Servidor: " .. (self.srvAddr ~= "" and self.srvAddr or "(limpo)"))
        elseif mode == "pc" then
          local clean = sanitizePcName(val)
          if clean == "" then clean = "NitroPC" end
          self.pcName = clean
          self:_log("PC: " .. self.pcName)
        elseif mode == "pass" then
          self.password = val
          self:_log(self.password ~= "" and "Senha definida" or "Senha limpa")
        elseif mode == "send" then
          if val ~= "" then self:_doUpload(nitro, val) end
        end
      elseif code == 14 then
        if #self.promptBuf > 0 then
          self.promptBuf = string.sub(self.promptBuf, 1, #self.promptBuf - 1)
        end
      elseif type(char) == "number" and char >= 32 and char <= 126 then
        self.promptBuf = self.promptBuf .. string.char(char)
      end
      return true
    end

    if code == 1 then
      return false
    elseif code == 200 then
      if #self.files > 0 and self.selected > 1 then self.selected = self.selected - 1 end
      return true
    elseif code == 208 then
      if #self.files > 0 and self.selected < #self.files then self.selected = self.selected + 1 end
      return true
    elseif code == 63 then
      self:_doList(nitro)
      return true
    elseif code == 28 then
      self:_doDownload(nitro)
      return true
    end
    return false
  end,

  onTouch = function(self, x, y, nitro)
    self:_init(nitro)
    if self.busy then
      self:_log("Aguarde...")
      return true
    end

    if self._btns then
      for _, b in ipairs(self._btns) do
        if y == b.y and x >= b.x and x < b.x + b.w then
          if b.action == "srv" then
            self.promptMode, self.promptBuf = "srv", self.srvAddr
          elseif b.action == "pc" then
            self.promptMode, self.promptBuf = "pc", self.pcName
          elseif b.action == "pass" then
            self.promptMode, self.promptBuf = "pass", ""
          elseif b.action == "list" then
            self:_doList(nitro)
          elseif b.action == "get" then
            self:_doDownload(nitro)
          elseif b.action == "put" then
            self.promptMode, self.promptBuf = "send", ""
          end
          return true
        end
      end
    end

    if self._rows then
      for _, r in ipairs(self._rows) do
        if y == r.y and x >= r.x and x < r.x + r.w then
          if self.selected == r.idx then
            self:_doDownload(nitro)
          else
            self.selected = r.idx
          end
          return true
        end
      end
    end
    return false
  end,

  onModem = function(self, addr, port, dist, msg, nitro)
    self:_init(nitro)
    if addr ~= self.srvAddr or type(msg) ~= "string" then
      return
    end
    local p = splitPipe(msg)
    if p[1] == "ERR" then
      self:_log("Servidor: " .. tostring(p[2] or "erro"))
    end
  end
}
