-- name: Drive Nitro
-- desc: Armazenamento de arquivos por computador pela rede
-- ver: 2.0
-- Limites: Rede local (sem fio ou cabo). Requer app aberto. Pasta /Download/drive/<pc>/.
-- Arquivos apenas guardados (nunca executados). Senha em texto puro.

local PORTA = 5010

-- Paleta NOC / Servidor
local PAL = {
  bg       = 0x090E17,
  header   = 0x0F172A,
  card     = 0x111C2D,
  cardHead = 0x1E293B,
  rowA     = 0x142238,
  rowB     = 0x0F1929,
  text     = 0xF1F5F9,
  cyan     = 0x38BDF8,
  dim      = 0x64748B,
  ok       = 0x10B981,
  warn     = 0xF59E0B,
  err      = 0xEF4444,
  gold     = 0xFBBF24,
  btnBg    = 0x2563EB,
  footer   = 0x1E293B,
}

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
  local api = { mode = "sem placa", portOpen = false, _sendFn = nil }

  api.id = function()
    if nitro.net and type(nitro.net.id) == "function" then
      local ok, id = pcall(nitro.net.id)
      if ok and id ~= nil and tostring(id) ~= "" then
        return tostring(id)
      end
    end
    return (api.mode == "com fio") and "Placa com fio (local)" or "sem-id"
  end

  api.open = function(port)
    if nitro.net and type(nitro.net.card) == "function" then
      local okC, hasW = pcall(nitro.net.card)
      if okC and hasW and type(nitro.net.door) == "function" then
        local pOk, okD = pcall(nitro.net.door, port)
        if pOk and okD then
          api.mode = "sem fio"
          api.portOpen = true
          api._sendFn = nitro.net.sendDoor
          return true
        end
      end
    end
    if nitro.wired and type(nitro.wired.card) == "function" then
      local okC, hasWd = pcall(nitro.wired.card)
      if okC and hasWd and type(nitro.wired.door) == "function" then
        local pOk, okD = pcall(nitro.wired.door, port)
        if pOk and okD then
          api.mode = "com fio"
          api.portOpen = true
          api._sendFn = nitro.wired.send
          return true
        end
      end
    end
    api.portOpen = false
    return false
  end

  api.send = function(addr, port, msg)
    if not api.portOpen or type(api._sendFn) ~= "function" then return false end
    if type(msg) ~= "string" or #msg > 1800 then return false end
    local pOk, okS = pcall(api._sendFn, addr, port, msg)
    return pOk and (okS == true)
  end

  return api
end

local function addBtn(btns, nitro, x, y, w, label, fg, bg, action)
  nitro.rect(x, y, w, 1, bg)
  nitro.put(x + 1, y, label, fg, bg, math.max(1, w - 2))
  btns[#btns + 1] = { x = x, y = y, w = w, action = action }
end

return {
  title = "Drive Nitro",
  w = 78,
  h = 24,

  _init = function(self, nitro)
    if self._inited then return end
    self._inited = true
    self.netApi = makeNet(nitro)
    self.portOpen = self.netApi.open(PORTA)
    self.serverId = self.netApi.id()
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
    self:_log(self.portOpen and ("Porta " .. PORTA .. " aberta (" .. self.netApi.mode .. ")") or ("Falha ao abrir porta " .. PORTA))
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
    return self.netApi.send(addr, PORTA, msg)
  end,

  _sendErr = function(self, addr, reason)
    self:_send(addr, "ERR|" .. tostring(reason))
    self:_log("ERR " .. string.sub(tostring(addr), 1, 8) .. ": " .. tostring(reason))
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
    if port ~= nil and port ~= PORTA then return end
    if type(msg) ~= "string" then return end

    local p = splitPipe(msg, 4)
    local cmd = p[1] or ""

    if cmd == "AUTH" then
      self:_handleAuth(addr, p[2] or "", p[3] or "", nitro)
    elseif cmd == "LIST" then
      self:_handleList(addr, nitro)
    elseif cmd == "PUT" then
      self:_handlePut(addr, p[2] or "", p[3] or "", p[4] or "")
    elseif cmd == "CHUNK" then
      local cp = splitPipe(msg, 3)
      self:_handleChunk(addr, cp[2] or "", cp[3] or "")
    elseif cmd == "END" then
      local ep = splitPipe(msg, 2)
      self:_handleEnd(addr, ep[2] or "", nitro)
    elseif cmd == "GET" then
      local gp = splitPipe(msg, 2)
      self:_handleGet(addr, gp[2] or "", nitro)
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
      if not self.portOpen then
        self.portOpen = self.netApi.open(PORTA)
        self.serverId = self.netApi.id()
      end
      self:_refreshPcs(nitro)
      self:_log("Atualizado (" .. tostring(#self.pcs) .. " PCs)")
      return true
    end

    return false
  end,

  onTouch = function(self, x, y, nitro)
    self:_init(nitro)
    if self._btns then
      for _, b in ipairs(self._btns) do
        if y == b.y and x >= b.x and x < b.x + b.w then
          if b.action == "pass" then
            self.editingPass = true
            self.passBuf = self.password
          elseif b.action == "refresh" then
            if not self.portOpen then
              self.portOpen = self.netApi.open(PORTA)
              self.serverId = self.netApi.id()
            end
            self:_refreshPcs(nitro)
            self:_log("Atualizado (" .. tostring(#self.pcs) .. " PCs)")
          end
          return true
        end
      end
    end
    return false
  end,

  body = function(self, nitro)
    self:_init(nitro)
    local ox, oy = self.x + 1, self.y + 1
    local w = math.max(46, (self.w or 78) - 2)
    local h = math.max(16, (self.h or 24) - 2)
    self._btns = {}

    nitro.rect(ox, oy, w, h, PAL.bg)

    -- Cabecalho NOC (2 linhas)
    nitro.rect(ox, oy, w, 2, PAL.header)
    nitro.put(ox + 2, oy, "▣ DRIVE NITRO SERVER", PAL.cyan, PAL.header, 24)

    local portTxt = self.portOpen and ("● PORTA " .. PORTA .. " ABERTA") or ("● PORTA " .. PORTA .. " FECHADA")
    local portCor = self.portOpen and PAL.ok or PAL.err

    local passBtn = "Definir senha"
    local refBtn  = "↻ F5"
    local bxRight = ox + w - 2
    addBtn(self._btns, nitro, bxRight - #passBtn - 1, oy, #passBtn + 2, passBtn,
      PAL.text, self.editingPass and PAL.btnBg or PAL.cardHead, "pass")
    addBtn(self._btns, nitro, bxRight - #passBtn - #refBtn - 4, oy, #refBtn + 2, refBtn,
      PAL.cyan, PAL.cardHead, "refresh")

    local pPos = bxRight - #passBtn - #refBtn - #portTxt - 6
    if pPos > ox + 24 then
      nitro.put(pPos, oy, portTxt, portCor, PAL.header, #portTxt)
    end

    -- Linha 2: ID completo do servidor (36 chars)
    nitro.put(ox + 2, oy + 1, "ID: " .. tostring(self.serverId), PAL.gold, PAL.header, w - 4)

    -- Barra de telemetria (linha 3)
    local sessCount = 0
    for _, s in pairs(self.sessions) do
      if s and s.auth then sessCount = sessCount + 1 end
    end
    local authTxt = (self.password ~= "") and "Protegido por senha" or "Acesso aberto (sem senha)"
    local stats = string.format("PCs: %d  |  Arquivos: %d  |  Sessoes: %d  |  %s",
      #self.pcs, self.totalFiles, sessCount, authTxt)
    nitro.put(ox + 2, oy + 2, stats, PAL.dim, PAL.bg, w - 4)

    -- Area principal em 2 colunas
    local mainY = oy + 3
    local mainH = math.max(8, h - 6)
    local pcW = math.floor((w - 3) * 0.38)
    local logW = (w - 3) - pcW
    local pcX = ox + 1
    local logX = pcX + pcW + 1

    -- Coluna Esquerda: PCs (/Download/drive/)
    nitro.rect(pcX, mainY, pcW, mainH, PAL.card)
    nitro.rect(pcX, mainY, pcW, 1, PAL.cardHead)
    nitro.put(pcX + 1, mainY, "CLIENTES (/drive/)", PAL.cyan, PAL.cardHead, pcW - 2)

    local visRows = mainH - 1
    if #self.pcs == 0 then
      nitro.put(pcX + 2, mainY + 2, "(nenhum PC conectado)", PAL.dim, PAL.card, pcW - 4)
    else
      local ativos = {}
      for _, s in pairs(self.sessions) do
        if s and s.auth and s.pc then ativos[s.pc] = true end
      end
      for i = 1, visRows do
        local idx = self.scroll + i
        local ry = mainY + i
        local rowBg = (i % 2 == 1) and PAL.rowA or PAL.rowB
        nitro.rect(pcX, ry, pcW, 1, rowBg)
        if idx <= #self.pcs then
          local item = self.pcs[idx]
          local online = ativos[item.name]
          nitro.put(pcX + 1, ry, online and "●" or "○", online and PAL.ok or PAL.dim, rowBg, 1)
          local countStr = tostring(item.count) .. " arq"
          nitro.put(pcX + 3, ry, item.name, PAL.text, rowBg, pcW - #countStr - 5)
          nitro.put(pcX + pcW - #countStr - 1, ry, countStr, PAL.cyan, rowBg, #countStr)
        end
      end
    end

    -- Coluna Direita: Log de eventos em tempo real
    nitro.rect(logX, mainY, logW, mainH, PAL.card)
    nitro.rect(logX, mainY, logW, 1, PAL.cardHead)
    nitro.put(logX + 1, mainY, "LOG DE EVENTOS", PAL.cyan, PAL.cardHead, logW - 2)

    local startLog = math.max(1, #self.logs - visRows + 1)
    for i = 0, visRows - 1 do
      local lIdx = startLog + i
      local ry = mainY + 1 + i
      local rowBg = (i % 2 == 0) and PAL.rowA or PAL.rowB
      nitro.rect(logX, ry, logW, 1, rowBg)
      if lIdx <= #self.logs then
        local txt = self.logs[lIdx]
        local cor = PAL.text
        if txt:find("^ERR") or txt:find("Falha") then cor = PAL.err
        elseif txt:find("^SALVO") or txt:find("^GET") or txt:find("aberta") then cor = PAL.ok
        elseif txt:find("^AUTH") then cor = PAL.cyan
        elseif txt:find("^PUT") then cor = PAL.gold
        end
        nitro.put(logX + 1, ry, txt, cor, rowBg, logW - 2)
      end
    end

    -- Rodape / Edicao de senha
    local footY = oy + h - 2
    nitro.rect(ox + 1, footY, w - 2, 2, PAL.footer)
    if self.editingPass then
      nitro.put(ox + 2, footY, "Nova senha (Enter salva, Esc cancela, vazio remove):", PAL.gold, PAL.footer, w - 4)
      nitro.put(ox + 2, footY + 1, self.passBuf .. "_", PAL.text, PAL.footer, w - 4)
    else
      nitro.put(ox + 2, footY, "Setas: rolar PCs | F5: atualizar | Clique [Definir senha] | Esc: sair", PAL.text, PAL.footer, w - 4)
      nitro.put(ox + 2, footY + 1, "Rede: " .. tostring(self.netApi.mode) .. " | Pasta: /Download/drive/<pc>/ | Max 64KB", PAL.dim, PAL.footer, w - 4)
    end
  end
}
