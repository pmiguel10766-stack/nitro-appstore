-- name: Drive Cliente
-- desc: Baixa e envia arquivos para o Drive Nitro
-- ver: 1.2
-- Limites: Rede local (sem fio ou cabo). Requer servidor Drive Nitro ativo.
-- Aceita respostas apenas do servidor configurado. Senha em texto puro.

local IDLE_LIMIT = 30   -- 3.0 s sem resposta (0.1 s por volta)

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

local function makeNet(nitro)
  local hasWireless = false
  if nitro.net and type(nitro.net.card) == "function" then
    local ok, c = pcall(nitro.net.card)
    if ok and c then hasWireless = true end
  end

  local api = {}
  if hasWireless then
    api.kind = "wireless"
    api.openPort = function(port)
      if nitro.net and type(nitro.net.door) == "function" then
        return pcall(nitro.net.door, port)
      end
      return false
    end
    api.send = function(addr, port, msg)
      if nitro.net and type(nitro.net.sendDoor) == "function" then
        return pcall(nitro.net.sendDoor, addr, port, msg)
      end
      return false
    end
  else
    api.kind = "wired"
    api.openPort = function(port)
      if nitro.wired and type(nitro.wired.door) == "function" then
        return pcall(nitro.wired.door, port)
      end
      return false
    end
    api.send = function(addr, port, msg)
      if nitro.wired and type(nitro.wired.send) == "function" then
        return pcall(nitro.wired.send, addr, port, msg)
      end
      return false
    end
  end
  return api
end

return {
  title = "Drive Cliente",
  w = 60,
  h = 20,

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
    if self.netApi and type(self.netApi.openPort) == "function" then
      self.netApi.openPort(5010)
    end
    self:_log("Pronto (" .. (self.netApi and self.netApi.kind or "rede") .. ":5010)")
  end,

  _log = function(self, txt)
    self.logs[#self.logs + 1] = tostring(txt)
    if #self.logs > 40 then
      table.remove(self.logs, 1)
    end
  end,

  _sendToServer = function(self, msg)
    if not self.srvAddr or self.srvAddr == "" then
      self:_log("Erro: defina o Servidor")
      return false
    end
    if not self.netApi or type(self.netApi.send) ~= "function" then
      self:_log("Erro: sem interface de rede")
      return false
    end
    local ok = self.netApi.send(self.srvAddr, 5010, msg)
    if not ok then
      self:_log("Erro ao enviar pacote")
      return false
    end
    return true
  end,

  -- espera uma resposta que bata com matchFn; so conta o tempo sem resposta
  _waitReply = function(self, nitro, matchFn)
    local idle = 0
    while idle < IDLE_LIMIT do
      local ev, _, remote, port, _, msg = nitro.pull(0.1)
      if ev == "modem_message" and remote == self.srvAddr and port == 5010 and type(msg) == "string" then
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

  -- sempre envia AUTH; sem senha, o servidor aceita pc vazio/sem senha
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
    self:_log("Autenticado como " .. pc)
    return true
  end,

  _doList = function(self, nitro)
    if self.busy then
      self:_log("aguarde")
      return
    end
    if not self.srvAddr or self.srvAddr == "" then
      self:_log("Erro: Servidor nao definido")
      return
    end
    self.busy = true
    self.busyLabel = "Listando..."
    if not self:_doAuth(nitro) then
      self.busy = false
      self.busyLabel = ""
      return
    end
    if not self:_sendToServer("LIST|") then
      self.busy = false
      self.busyLabel = ""
      return
    end

    local tempList = {}
    local gotEnd = false
    local errMsg = "tempo esgotado"
    local idle = 0
    while idle < IDLE_LIMIT do
      local ev, _, remote, port, _, msg = nitro.pull(0.1)
      if ev == "modem_message" and remote == self.srvAddr and port == 5010 and type(msg) == "string" then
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
      self:_log("Lista recebida: " .. tostring(#self.files) .. " arquivo(s)")
    else
      self:_log("Listar: " .. errMsg)
    end
  end,

  _doDownload = function(self, nitro)
    if self.busy then
      self:_log("aguarde")
      return
    end
    local item = self.files[self.selected]
    if not item then
      self:_log("Nenhum arquivo selecionado")
      return
    end
    local fullPath, cleanName = normalizeDownloadPath(item.name)
    if not fullPath then
      self:_log("Nome de arquivo invalido")
      return
    end

    self.busy = true
    self.busyLabel = "Baixando..."
    if not self:_doAuth(nitro) then
      self.busy = false
      self.busyLabel = ""
      return
    end
    if not self:_sendToServer("GET|" .. cleanName) then
      self.busy = false
      self.busyLabel = ""
      return
    end

    local chunks = {}
    local expectedParts = nil
    local finished = false
    local errMsg = "tempo esgotado"
    local idle = 0
    while idle < IDLE_LIMIT do
      local ev, _, remote, port, _, msg = nitro.pull(0.1)
      if ev == "modem_message" and remote == self.srvAddr and port == 5010 and type(msg) == "string" then
        idle = 0
        local p = splitPipe(msg)
        if p[1] == "FILE" and p[2] == cleanName then
          expectedParts = tonumber(p[4])
        elseif p[1] == "CHUNK" then
          local idx = tonumber(p[2])
          if idx then
            chunks[idx] = table.concat(p, "|", 3)
          end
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
      self:_log("Download falhou (" .. cleanName .. "): " .. errMsg)
      return
    end

    local maxIdx = #chunks
    if expectedParts and expectedParts > maxIdx then
      maxIdx = expectedParts
    end
    local assembled = {}
    for i = 1, maxIdx do
      assembled[#assembled + 1] = chunks[i] or ""
    end
    local content = table.concat(assembled)

    if type(nitro.writeFile) == "function" then
      local ok, wErr = pcall(nitro.writeFile, fullPath, content)
      if ok and wErr ~= false then
        self:_log("Baixado: " .. cleanName .. " (" .. tostring(#content) .. "B)")
      else
        self:_log("Erro ao salvar " .. cleanName)
      end
    else
      self:_log("Erro: writeFile indisponivel")
    end
  end,

  _doUpload = function(self, nitro, rawName)
    if self.busy then
      self:_log("aguarde")
      return
    end
    local fullPath, cleanName = normalizeDownloadPath(rawName)
    if not fullPath then
      self:_log("Nome invalido para envio")
      return
    end
    if type(nitro.readFile) ~= "function" then
      self:_log("Erro: readFile indisponivel")
      return
    end
    local okRead, content = pcall(nitro.readFile, fullPath)
    if not okRead or type(content) ~= "string" then
      self:_log("Arquivo nao encontrado em /Download/: " .. cleanName)
      return
    end

    self.busy = true
    self.busyLabel = "Enviando..."
    if not self:_doAuth(nitro) then
      self.busy = false
      self.busyLabel = ""
      return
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
      self.busy = false
      self.busyLabel = ""
      return
    end
    local ready, rErr = self:_waitReply(nitro, function(p)
      return p[1] == "OK" and p[2] == "pronto"
    end)
    if not ready then
      self.busy = false
      self.busyLabel = ""
      self:_log("Envio recusado (" .. cleanName .. "): " .. tostring(rErr))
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
        if ack then
          acked = true
          break
        end
        lastErr = tostring(cErr)
      end
      if not acked then
        self.busy = false
        self.busyLabel = ""
        self:_log("Falha parte " .. tostring(idx) .. " (" .. cleanName .. "): " .. lastErr)
        return
      end
    end

    if not self:_sendToServer("END|" .. cleanName) then
      self.busy = false
      self.busyLabel = ""
      return
    end
    local saved, sErr = self:_waitReply(nitro, function(p)
      return p[1] == "OK" and p[2] == "salvo"
    end)
    self.busy = false
    self.busyLabel = ""
    if saved then
      self:_log("Enviado: " .. cleanName .. " (" .. tostring(totalLen) .. "B)")
    else
      self:_log("Fim sem OK|salvo (" .. cleanName .. "): " .. tostring(sErr))
    end
  end,

  body = function(self, nitro)
    self:_init(nitro)
    local c = nitro.colors
    local w = self.w or 60
    local h = self.h or 20

    nitro.rect(1, 1, w, h, c.bg)

    local function drawBtn(x, label, active)
      local bg = active and c.accent or c.panel
      local fg = active and c.bg or c.text
      local txt = "[" .. label .. "]"
      nitro.rect(x, 1, #txt, 1, bg)
      nitro.put(x, 1, txt, fg, bg)
      return x + #txt + 1
    end

    local bx = 2
    bx = drawBtn(bx, "Servidor", self.promptMode == "srv")
    bx = drawBtn(bx, "Pc", self.promptMode == "pc")
    bx = drawBtn(bx, "Senha", self.promptMode == "pass")
    bx = drawBtn(bx, "Listar", false)
    bx = drawBtn(bx, "Baixar", false)
    drawBtn(bx, "Enviar", self.promptMode == "send")

    local srvDisp = (self.srvAddr ~= "") and string.sub(self.srvAddr, 1, 12) or "(nenhum)"
    local passDisp = (self.password ~= "") and string.rep("*", math.min(6, #self.password)) or "(vazia)"
    local stText = self.busy and ("[" .. self.busyLabel .. "]") or "Pronto"
    local infoLine = "Srv:" .. srvDisp .. " Pc:" .. self.pcName .. " Senha:" .. passDisp
    nitro.put(2, 2, string.sub(infoLine, 1, w - 16), c.dim, c.bg)
    nitro.put(w - #stText, 2, stText, self.busy and c.warn or c.ok, c.bg)

    local listW = 35
    local listH = 11
    nitro.rect(2, 3, listW, listH + 1, c.panel)
    nitro.put(3, 3, "Arquivos no servidor (" .. tostring(#self.files) .. ")", c.accent, c.panel)

    if #self.files == 0 then
      nitro.put(4, 5, "(vazio - F5 ou Listar)", c.dim, c.panel)
    else
      if self.selected < 1 then self.selected = 1 end
      if self.selected > #self.files then self.selected = #self.files end
      if self.selected <= self.scroll then
        self.scroll = math.max(0, self.selected - 1)
      elseif self.selected > self.scroll + listH then
        self.scroll = self.selected - listH
      end
      for i = 1, listH do
        local idx = self.scroll + i
        local y = 3 + i
        if idx <= #self.files then
          local f = self.files[idx]
          local isSel = (idx == self.selected)
          local rBg = isSel and c.accent or c.panel
          local rFg = isSel and c.bg or c.text
          nitro.rect(3, y, listW - 2, 1, rBg)
          local line = string.format("%s (%dB)", tostring(f.name), tonumber(f.size) or 0)
          nitro.put(3, y, string.sub(line, 1, listW - 2), rFg, rBg)
        end
      end
    end

    local logX = 38
    local logW = w - logX
    nitro.rect(logX, 3, logW, listH + 1, c.panel)
    nitro.put(logX + 1, 3, "Log", c.accent, c.panel)
    local startLog = math.max(1, #self.logs - listH + 1)
    for i = 0, listH - 1 do
      local lIdx = startLog + i
      if lIdx <= #self.logs then
        nitro.put(logX + 1, 4 + i, string.sub(self.logs[lIdx], 1, logW - 2), c.text, c.panel)
      end
    end

    nitro.rect(2, 15, w - 2, 2, c.panel)
    if self.promptMode then
      local label = "Entrada: "
      if self.promptMode == "srv" then label = "Endereco Servidor: "
      elseif self.promptMode == "pc" then label = "Nome do PC [A-Za-z0-9_-]: "
      elseif self.promptMode == "pass" then label = "Senha (opcional): "
      elseif self.promptMode == "send" then label = "Arquivo em /Download/: "
      end
      nitro.put(3, 15, label, c.warn, c.panel)
      nitro.put(3, 16, string.sub(self.promptBuf .. "_", 1, w - 4), c.text, c.panel)
    else
      nitro.put(3, 15, "Setas: mover | Enter: baixar | F5: listar | Esc: sair", c.dim, c.panel)
      nitro.put(3, 16, "Local: /Download/ | Porta: 5010 -> Srv: 5010", c.dim, c.panel)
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
          self:_log("Servidor definido: " .. (self.srvAddr ~= "" and self.srvAddr or "(limpo)"))
        elseif mode == "pc" then
          local clean = sanitizePcName(val)
          if clean == "" then clean = "NitroPC" end
          self.pcName = clean
          self:_log("PC definido: " .. self.pcName)
        elseif mode == "pass" then
          self.password = val
          self:_log(self.password ~= "" and "Senha atualizada" or "Senha limpa")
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
      self:_log("aguarde")
      return true
    end

    if y == 1 then
      local buttons = {
        { label = "Servidor", action = "srv" },
        { label = "Pc", action = "pc" },
        { label = "Senha", action = "pass" },
        { label = "Listar", action = "list" },
        { label = "Baixar", action = "get" },
        { label = "Enviar", action = "put" },
      }
      local bx = 2
      for i = 1, #buttons do
        local b = buttons[i]
        local bw = #b.label + 2
        if x >= bx and x < bx + bw then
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
        bx = bx + bw + 1
      end
    elseif y >= 4 and y <= 14 and x >= 3 and x <= 36 then
      local idx = self.scroll + (y - 3)
      if idx >= 1 and idx <= #self.files then
        self.selected = idx
        return true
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
      self:_log("Servidor ERR: " .. tostring(p[2] or ""))
    end
  end
}
