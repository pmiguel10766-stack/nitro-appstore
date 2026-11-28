-- name: Drive Nitro
-- desc: Armazenamento de arquivos por computador pela rede
-- ver: 1.1
-- Limites: Rede local (sem fio ou cabo). Requer app aberto. Pasta /Download/drive/<pc>/. Arquivos apenas guardados (nunca executados). Senha em texto puro.

local function splitPipe(str, maxParts)
  local out = {}
  local pos = 1
  local count = 0
  while true do
    count = count + 1
    if maxParts and count >= maxParts then
      out[#out + 1] = string.sub(str, pos)
      break
    end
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

local function validPcName(s)
  if type(s) ~= "string" then return false end
  if #s < 1 or #s > 24 then return false end
  for i = 1, #s do
    local b = string.byte(s, i)
    local ok = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b == 45
    if not ok then return false end
  end
  return true
end

local function validFileName(s)
  if type(s) ~= "string" then return false end
  if #s < 1 or #s > 64 then return false end
  if string.sub(s, 1, 1) == "." then return false end
  if string.find(s, "..", 1, true) then return false end
  if string.find(s, "/", 1, true) or string.find(s, "\\", 1, true) then return false end
  for i = 1, #s do
    local b = string.byte(s, i)
    local ok = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
      or b == 95 or b == 45 or b == 46 or b == 32
    if not ok then return false end
  end
  return true
end

local function makeNet(nitro)
  local wireless = false
  if nitro.net and type(nitro.net.card) == "function" then
    local ok, res = pcall(nitro.net.card)
    if ok and res then wireless = true end
  end

  local api = {}
  if wireless then
    api.mode = "wireless"
    api.id = function()
      if nitro.net and type(nitro.net.id) == "function" then
        local ok, id = pcall(nitro.net.id)
        if ok and id ~= nil then return tostring(id) end
      end
      return "sem-id"
    end
    api.open = function(port)
      if nitro.net and type(nitro.net.door) == "function" then
        local ok, res = pcall(nitro.net.door, port)
        return ok and (res == true or res == nil)
      end
      return false
    end
    api.send = function(addr, port, msg)
      if type(msg) ~= "string" or #msg > 1800 then return false end
      if nitro.net and type(nitro.net.sendDoor) == "function" then
        local ok, res = pcall(nitro.net.sendDoor, addr, port, msg)
        return ok and (res == true or res == nil)
      end
      return false
    end
  else
    api.mode = "wired"
    api.id = function()
      if nitro.wired and type(nitro.wired.card) == "function" then
        local ok, c = pcall(nitro.wired.card)
        if ok and type(c) == "table" and c.address then
          return tostring(c.address)
        end
      end
      if nitro.net and type(nitro.net.id) == "function" then
        local ok, id = pcall(nitro.net.id)
        if ok and id ~= nil then return tostring(id) end
      end
      return "sem-id"
    end
    api.open = function(port)
      if nitro.wired and type(nitro.wired.door) == "function" then
        local ok, res = pcall(nitro.wired.door, port)
        return ok and (res == true or res == nil)
      end
      return false
    end
    api.send = function(addr, port, msg)
      if type(msg) ~= "string" or #msg > 1800 then return false end
      if nitro.wired and type(nitro.wired.send) == "function" then
        local ok, res = pcall(nitro.wired.send, addr, port, msg)
        return ok and (res == true or res == nil)
      end
      return false
    end
  end
  return api
end

return {
  title = "Drive Nitro",
  w = 60,
  h = 20,

  _init = function(self, nitro)
    if self._inited then return end
    self._inited = true
    self.netApi = makeNet(nitro)
    self.serverId = self.netApi.id()
    self.portOpen = self.netApi.open(5010)
    self.password = ""
    self.editingPass = false
    self.passBuf = ""
    self.sessions = {}
    self.uploads = {}
    self.pcs = {}
    self.totalFiles = 0
    self.scroll = 0
    self.logs = {}

    self:_ensureBaseDirs(nitro)
    self:_refreshPcs(nitro)
    self:_log(self.portOpen and "Porta 5010 aberta" or "Falha ao abrir 5010")
  end,

  _log = function(self, txt)
    self.logs[#self.logs + 1] = tostring(txt)
    if #self.logs > 50 then
      table.remove(self.logs, 1)
    end
  end,

  _ensureBaseDirs = function(self, nitro)
    if type(nitro.mkdir) == "function" then
      pcall(nitro.mkdir, "/Download")
      pcall(nitro.mkdir, "/Download/drive")
    end
  end,

  _pcDir = function(pcName)
    return "/Download/drive/" .. pcName
  end,

  _filePath = function(pcName, fileName)
    return "/Download/drive/" .. pcName .. "/" .. fileName
  end,

  _refreshPcs = function(self, nitro)
    self:_ensureBaseDirs(nitro)
    local list = {}
    local total = 0
    if type(nitro.listDir) == "function" then
      local ok, dirs = pcall(nitro.listDir, "/Download/drive")
      if ok and type(dirs) == "table" then
        for i = 1, #dirs do
          local raw = tostring(dirs[i] or "")
          local clean = raw:gsub("/+$", "")
          if validPcName(clean) then
            local fCount = 0
            local okF, files = pcall(nitro.listDir, "/Download/drive/" .. clean)
            if okF and type(files) == "table" then
              for j = 1, #files do
                local fn = tostring(files[j] or ""):gsub("/+$", "")
                if validFileName(fn) then
                  fCount = fCount + 1
                end
              end
            end
            list[#list + 1] = { name = clean, count = fCount }
            total = total + fCount
          end
        end
      end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    self.pcs = list
    self.totalFiles = total
    if self.scroll > math.max(0, #self.pcs - 1) then
      self.scroll = math.max(0, #self.pcs - 1)
    end
  end,

  _send = function(self, addr, msg)
    if not self.portOpen then return false end
    return self.netApi.send(addr, 5010, msg)
  end,

  _sendErr = function(self, addr, reason)
    self:_send(addr, "ERR|" .. tostring(reason))
    self:_log("ERR->" .. string.sub(tostring(addr), 1, 8) .. ": " .. tostring(reason))
  end,

  _handleAuth = function(self, addr, pcName, pass, nitro)
    if not validPcName(pcName) then
      self:_sendErr(addr, "nome invalido")
      return
    end
    if self.password ~= "" and pass ~= self.password then
      self.sessions[addr] = { pc = pcName, auth = false }
      self:_sendErr(addr, "senha invalida")
      return
    end
    self:_ensureBaseDirs(nitro)
    if type(nitro.mkdir) == "function" then
      pcall(nitro.mkdir, self._pcDir(pcName))
    end
    self.sessions[addr] = { pc = pcName, auth = true }
    self:_refreshPcs(nitro)
    self:_send(addr, "OK|autenticado")
    self:_log("AUTH " .. pcName .. " (" .. string.sub(tostring(addr), 1, 8) .. ")")
  end,

  _handleList = function(self, addr, nitro)
    local sess = self.sessions[addr]
    if not sess or not sess.auth or not validPcName(sess.pc) then
      self:_sendErr(addr, "nao autenticado")
      return
    end
    local dir = self._pcDir(sess.pc)
    local items = {}
    if type(nitro.listDir) == "function" then
      local ok, names = pcall(nitro.listDir, dir)
      if ok and type(names) == "table" then
        for i = 1, #names do
          local fn = tostring(names[i] or ""):gsub("/+$", "")
          if validFileName(fn) then
            local sz = 0
            if type(nitro.readFile) == "function" then
              local okR, data = pcall(nitro.readFile, self._filePath(sess.pc, fn))
              if okR and type(data) == "string" then
                sz = #data
              end
            end
            items[#items + 1] = { name = fn, size = sz }
          end
        end
      end
    end

    if #items == 0 then
      self:_send(addr, "LISTR|0||")
    else
      for i = 1, #items do
        self:_send(addr, "LISTR|" .. tostring(i) .. "|" .. items[i].name .. "|" .. tostring(items[i].size))
      end
    end
    self:_send(addr, "LISTEND|" .. tostring(#items))
    self:_log("LIST " .. sess.pc .. " (" .. tostring(#items) .. ")")
  end,

  _handlePut = function(self, addr, name, sizeStr, partsStr)
    local sess = self.sessions[addr]
    if not sess or not sess.auth or not validPcName(sess.pc) then
      self:_sendErr(addr, "nao autenticado")
      return
    end
    if not validFileName(name) then
      self:_sendErr(addr, "arquivo invalido")
      return
    end
    local size = tonumber(sizeStr)
    local parts = tonumber(partsStr)
    if not size or not parts or size < 0 or parts < 1 or math.floor(size) ~= size or math.floor(parts) ~= parts then
      self:_sendErr(addr, "parametros invalidos")
      return
    end
    if size > 65536 or parts > 60 then
      self:_sendErr(addr, "limite excedido")
      return
    end

    self.uploads[addr] = {
      name = name,
      size = size,
      parts = parts,
      chunks = {},
      received = 0
    }
    self:_send(addr, "OK|pronto")
    self:_log("PUT " .. sess.pc .. "/" .. name .. " (" .. tostring(parts) .. "p)")
  end,

  _handleChunk = function(self, addr, nStr, data)
    local sess = self.sessions[addr]
    if not sess or not sess.auth then
      self:_sendErr(addr, "nao autenticado")
      return
    end
    local up = self.uploads[addr]
    if not up then
      self:_sendErr(addr, "sem envio ativo")
      return
    end
    local n = tonumber(nStr)
    if not n or math.floor(n) ~= n or n < 1 or n > up.parts then
      self:_sendErr(addr, "parte invalida")
      return
    end
    if type(data) ~= "string" or #data > 1700 then
      self:_sendErr(addr, "parte grande")
      return
    end
    if up.chunks[n] == nil then
      up.received = up.received + 1
    end
    up.chunks[n] = data
    self:_send(addr, "OK|parte|" .. tostring(n))
  end,

  _handleEnd = function(self, addr, name, nitro)
    local sess = self.sessions[addr]
    if not sess or not sess.auth or not validPcName(sess.pc) then
      self:_sendErr(addr, "nao autenticado")
      return
    end
    local up = self.uploads[addr]
    self.uploads[addr] = nil
    if not up or (name ~= "" and name ~= up.name) then
      self:_sendErr(addr, "incompleto")
      return
    end
    if up.received < up.parts then
      self:_sendErr(addr, "incompleto")
      return
    end

    local buf = {}
    for i = 1, up.parts do
      if type(up.chunks[i]) ~= "string" then
        self:_sendErr(addr, "incompleto")
        return
      end
      buf[i] = up.chunks[i]
    end
    local fullData = table.concat(buf)
    if #fullData ~= up.size or #fullData > 65536 then
      self:_sendErr(addr, "incompleto")
      return
    end

    self:_ensureBaseDirs(nitro)
    if type(nitro.mkdir) == "function" then
      pcall(nitro.mkdir, self._pcDir(sess.pc))
    end
    if type(nitro.writeFile) ~= "function" then
      self:_sendErr(addr, "falha gravar")
      return
    end

    local okW, resW = pcall(nitro.writeFile, self._filePath(sess.pc, up.name), fullData)
    if not okW or resW == false then
      self:_sendErr(addr, "falha gravar")
      return
    end

    self:_refreshPcs(nitro)
    self:_send(addr, "OK|salvo")
    self:_log("SALVO " .. sess.pc .. "/" .. up.name)
  end,

  _handleGet = function(self, addr, name, nitro)
    local sess = self.sessions[addr]
    if not sess or not sess.auth or not validPcName(sess.pc) then
      self:_sendErr(addr, "nao autenticado")
      return
    end
    if not validFileName(name) then
      self:_sendErr(addr, "arquivo invalido")
      return
    end
    if type(nitro.readFile) ~= "function" then
      self:_sendErr(addr, "nao encontrado")
      return
    end

    local okR, content = pcall(nitro.readFile, self._filePath(sess.pc, name))
    if not okR or type(content) ~= "string" then
      self:_sendErr(addr, "nao encontrado")
      return
    end

    local size = #content
    local chunkSize = 1700
    local parts = {}
    if size == 0 then
      parts[1] = ""
    else
      local pos = 1
      while pos <= size do
        parts[#parts + 1] = string.sub(content, pos, math.min(size, pos + chunkSize - 1))
        pos = pos + chunkSize
      end
    end

    self:_send(addr, "FILE|" .. name .. "|" .. tostring(size) .. "|" .. tostring(#parts))
    for i = 1, #parts do
      self:_send(addr, "CHUNK|" .. tostring(i) .. "|" .. parts[i])
      nitro.pull(0.05)
    end
    self:_send(addr, "END|" .. name)
    self:_log("GET " .. sess.pc .. "/" .. name)
  end,

  onModem = function(self, addr, port, dist, msg, nitro)
    self:_init(nitro)
    if not self.portOpen then return end
    if port ~= nil and port ~= 5010 then return end
    if type(msg) ~= "string" then return end

    local p = splitPipe(msg, 4)
    local cmd = p[1] or ""

    if cmd == "AUTH" then
      self:_handleAuth(addr, p[2] or "", p[3] or "", nitro)
    elseif cmd == "LIST" then
      self:_handleList(addr, nitro)
    elseif cmd == "PUT" then
      local fullPut = splitPipe(msg, 4)
      self:_handlePut(addr, fullPut[2] or "", fullPut[3] or "", fullPut[4] or "")
    elseif cmd == "CHUNK" then
      local chunkParts = splitPipe(msg, 3)
      self:_handleChunk(addr, chunkParts[2] or "", chunkParts[3] or "")
    elseif cmd == "END" then
      local endParts = splitPipe(msg, 2)
      self:_handleEnd(addr, endParts[2] or "", nitro)
    elseif cmd == "GET" then
      local getParts = splitPipe(msg, 2)
      self:_handleGet(addr, getParts[2] or "", nitro)
    else
      self:_sendErr(addr, "comando desconhecido")
    end
  end,

  onKey = function(self, char, code, nitro)
    self:_init(nitro)

    if self.editingPass then
      if code == 1 then
        self.editingPass = false
        self.passBuf = ""
        return true
      elseif code == 28 then
        self.password = self.passBuf
        self.editingPass = false
        self.passBuf = ""
        self:_log(self.password ~= "" and "Senha definida" or "Senha removida")
        return true
      elseif code == 14 then
        if #self.passBuf > 0 then
          self.passBuf = string.sub(self.passBuf, 1, #self.passBuf - 1)
        end
        return true
      else
        if type(char) == "number" and char >= 32 and char <= 126 then
          self.passBuf = self.passBuf .. string.char(char)
        end
        return true
      end
    end

    if code == 1 then
      return false
    elseif code == 200 then
      if self.scroll > 0 then
        self.scroll = self.scroll - 1
      end
      return true
    elseif code == 208 then
      if self.scroll < math.max(0, #self.pcs - 1) then
        self.scroll = self.scroll + 1
      end
      return true
    elseif code == 63 then
      self:_refreshPcs(nitro)
      self:_log("Atualizado (" .. tostring(#self.pcs) .. " PCs)")
      return true
    end

    return false
  end,

  onTouch = function(self, x, y, nitro)
    self:_init(nitro)
    local btnLabel = "[Definir senha]"
    local bx = (self.w or 60) - #btnLabel - 1
    if y == 1 and x >= bx and x < bx + #btnLabel then
      self.editingPass = true
      self.passBuf = self.password
      return true
    end
    return false
  end,

  body = function(self, nitro)
    self:_init(nitro)
    local c = nitro.colors
    local w = self.w or 60
    local h = self.h or 20

    nitro.rect(1, 1, w, h, c.bg)

    local portTxt = self.portOpen and "5010:ABERTA" or "5010:FECHADA"
    local portCol = self.portOpen and c.ok or c.err
    local idShort = string.sub(tostring(self.serverId), 1, 16)
    nitro.put(2, 1, "Srv:" .. idShort, c.accent, c.bg, 26)
    nitro.put(29, 1, portTxt, portCol, c.bg, 13)

    local btnLabel = "[Definir senha]"
    local bx = w - #btnLabel - 1
    nitro.rect(bx, 1, #btnLabel, 1, self.editingPass and c.accent or c.panel)
    nitro.put(bx, 1, btnLabel, self.editingPass and c.bg or c.text, self.editingPass and c.accent or c.panel)

    local passTxt = (self.password ~= "") and "com senha" or "sem senha"
    local stats = string.format("PCs:%d | Arq:%d | %s", #self.pcs, self.totalFiles, passTxt)
    nitro.put(2, 2, stats, c.dim, c.bg, w - 3)

    local pcW = 27
    local listH = 12
    nitro.rect(2, 3, pcW, listH + 2, c.panel)
    nitro.put(3, 3, "PCs (/Download/drive/)", c.accent, c.panel, pcW - 2)

    if #self.pcs == 0 then
      nitro.put(4, 5, "(nenhum PC ainda)", c.dim, c.panel, pcW - 4)
    else
      for i = 1, listH do
        local idx = self.scroll + i
        local y = 3 + i
        if idx <= #self.pcs then
          local item = self.pcs[idx]
          local line = string.format("%s (%d)", item.name, item.count)
          nitro.put(3, y, line, c.text, c.panel, pcW - 2)
        end
      end
    end

    local logX = 30
    local logW = w - logX
    nitro.rect(logX, 3, logW, listH + 2, c.panel)
    nitro.put(logX + 1, 3, "Log de eventos", c.accent, c.panel, logW - 2)

    local startLog = math.max(1, #self.logs - listH + 1)
    for i = 0, listH - 1 do
      local lIdx = startLog + i
      local y = 4 + i
      if lIdx <= #self.logs then
        nitro.put(logX + 1, y, self.logs[lIdx], c.text, c.panel, logW - 2)
      end
    end

    nitro.rect(2, 17, w - 2, 2, c.panel)
    if self.editingPass then
      nitro.put(3, 17, "Nova senha (Enter salva, Esc cancela):", c.warn, c.panel, w - 4)
      nitro.put(3, 18, self.passBuf .. "_", c.text, c.panel, w - 4)
    else
      nitro.put(3, 17, "Setas: rolar | F5: atualizar | Esc: fechar", c.dim, c.panel, w - 4)
      nitro.put(3, 18, "Modo: " .. tostring(self.netApi.mode) .. " | Max 64KB / 60 partes", c.dim, c.panel, w - 4)
    end
  end
}
