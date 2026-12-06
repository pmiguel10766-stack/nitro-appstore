-- name: NitroSnap
-- desc: Backup de arquivos do usuario e verificacao do sistema
-- ver: 1.0
-- Limites:
-- - So copia arquivos para /Download/snapshot/. Nao grava em /nitro, /apps nem /init.lua.
-- - So le /nitro, /init.lua e /apps para verificar; nunca altera esses arquivos.
-- - Nao executa nenhum arquivo que le.
-- - Nao usa internet.

local MAX_FILE_SIZE = 65536
local SNAP_ROOT = "/Download/snapshot"
local KEEP_COUNT = 3
local LOG_MAX = 120

local state = {
  initDone = false,
  lastSnap = "nenhum",
  selBtn = 1,
  scroll = 0,
  viewW = 58,
  logH = 12,
  ox = 1,
  oy = 1,
  logs = {
    { text = "NitroSnap pronto. Selecione uma acao.", color = "dim" }
  }
}

-- Calcula origem e area util dentro da borda da janela
local function getBounds(self)
  local wx = self.x or self.wx or self.ox
  local wy = self.y or self.wy or self.oy
  local w = self.w or 60
  local h = self.h or 20
  local ox, oy, iw, ih
  if wx and wy then
    ox = wx + 1
    oy = wy + 1
    iw = math.max(20, w - 2)
    ih = math.max(10, h - 2)
  else
    ox = 1
    oy = 1
    iw = w
    ih = h
  end
  state.ox = ox
  state.oy = oy
  state.viewW = iw
  state.logH = math.max(4, ih - 6)
  return ox, oy, iw, ih
end

-- Adiciona linha ao log com quebra automatica de largura
local function addLog(msg, colorKey)
  local s = tostring(msg or "")
  local ck = colorKey or "text"
  local vw = state.viewW
  if #s == 0 then
    table.insert(state.logs, { text = "", color = ck })
  else
    local pos = 1
    while pos <= #s do
      local part = string.sub(s, pos, pos + vw - 1)
      table.insert(state.logs, { text = part, color = ck })
      pos = pos + vw
    end
  end
  while #state.logs > LOG_MAX do
    table.remove(state.logs, 1)
  end
  local maxScroll = #state.logs - state.logH
  if maxScroll < 0 then
    maxScroll = 0
  end
  state.scroll = maxScroll
end

-- Leitura segura de arquivo
local function safeRead(nitro, path)
  local ok, res = pcall(nitro.readFile, path)
  if ok and type(res) == "string" then
    return res
  end
  return nil
end

-- Listagem segura de diretorio
local function safeList(nitro, path)
  local ok, res = pcall(nitro.listDir, path)
  if ok and type(res) == "table" then
    return res
  end
  return nil
end

-- Normaliza nome de entrada removendo barra final
local function stripSlash(name)
  if string.sub(name, -1) == "/" then
    return string.sub(name, 1, -2), true
  end
  return name, false
end

-- Garante criacao de pastas dentro de /Download/
local function ensureDir(nitro, path)
  local cur = ""
  for part in string.gmatch(path, "[^/]+") do
    cur = cur .. "/" .. part
    if cur ~= "/Download" then
      pcall(nitro.mkdir, cur)
    end
  end
end

-- Gera nome de pasta novo baseado em numero sequencial para nunca sobrescrever
local function nextSnapName(nitro)
  ensureDir(nitro, SNAP_ROOT)
  local entries = safeList(nitro, SNAP_ROOT)
  local maxNum = 0
  local used = {}
  if entries then
    for _, raw in ipairs(entries) do
      local clean = stripSlash(raw)
      used[clean] = true
      local numStr = string.match(clean, "^snap_(%d+)$") or string.match(clean, "^(%d+)$")
      if numStr then
        local n = tonumber(numStr)
        if n and n > maxNum then
          maxNum = n
        end
      end
    end
  end
  local idx = maxNum + 1
  local candidate = string.format("snap_%04d", idx)
  while used[candidate] do
    idx = idx + 1
    candidate = string.format("snap_%04d", idx)
  end
  return candidate
end

-- Atualiza o registro do ultimo snapshot apenas na inicializacao
local function refreshLastSnap(nitro)
  local entries = safeList(nitro, SNAP_ROOT)
  if not entries or #entries == 0 then
    return
  end
  local list = {}
  for _, raw in ipairs(entries) do
    local clean = stripSlash(raw)
    if clean ~= "" then
      table.insert(list, clean)
    end
  end
  table.sort(list)
  if #list > 0 then
    state.lastSnap = list[#list]
  end
end

-- Coleta recursiva de arquivos em uma pasta de origem
local function collectFiles(nitro, baseDir, outFiles, outBlocked)
  local entries = safeList(nitro, baseDir)
  if not entries then
    table.insert(outBlocked, baseDir)
    return
  end
  for _, raw in ipairs(entries) do
    local clean, hadSlash = stripSlash(raw)
    if clean ~= "" and clean ~= "." and clean ~= ".." then
      local fullPath = baseDir .. "/" .. clean
      if hadSlash then
        collectFiles(nitro, fullPath, outFiles, outBlocked)
      else
        local content = safeRead(nitro, fullPath)
        if content ~= nil then
          table.insert(outFiles, fullPath)
        else
          local sub = safeList(nitro, fullPath)
          if sub ~= nil then
            collectFiles(nitro, fullPath, outFiles, outBlocked)
          end
        end
      end
    end
  end
end

-- Etapa de copia: cria snapshot de /cfg e /apps em /Download/snapshot/<nome>/
local function runSnapshot(nitro)
  addLog("Iniciando snapshot...", "accent")
  local snapName = nextSnapName(nitro)
  local destBase = SNAP_ROOT .. "/" .. snapName
  ensureDir(nitro, destBase)

  local files = {}
  local blocked = {}
  collectFiles(nitro, "/cfg", files, blocked)
  collectFiles(nitro, "/apps", files, blocked)

  for _, b in ipairs(blocked) do
    addLog("Origem indisponivel: " .. b, "warn")
  end

  local copied = 0
  local skipped = {}
  local indexLines = {}

  for _, srcPath in ipairs(files) do
    local data = safeRead(nitro, srcPath)
    if data ~= nil then
      local sz = #data
      if sz > MAX_FILE_SIZE then
        table.insert(skipped, srcPath .. " (" .. tostring(sz) .. " B)")
        addLog("Pulado (>64KB): " .. srcPath, "warn")
      else
        local relDir = string.match(srcPath, "^(.*)/[^/]+$")
        if relDir and relDir ~= "" then
          ensureDir(nitro, destBase .. relDir)
        end
        local okW = pcall(nitro.writeFile, destBase .. srcPath, data)
        if okW then
          copied = copied + 1
          table.insert(indexLines, srcPath .. ", " .. tostring(sz))
        else
          addLog("Falha ao gravar: " .. srcPath, "err")
        end
      end
    else
      addLog("Falha ao ler: " .. srcPath, "err")
    end
    -- Pausa obrigatoria entre arquivos para nao travar o sistema
    nitro.pull(0.05)
  end

  -- Grava indice.txt com caminho e tamanho de cada arquivo copiado
  local indexText = table.concat(indexLines, "\n")
  if #indexText > MAX_FILE_SIZE then
    indexText = string.sub(indexText, 1, MAX_FILE_SIZE)
  end
  pcall(nitro.writeFile, destBase .. "/indice.txt", indexText)

  state.lastSnap = snapName
  local summary = string.format(
    "Snapshot %s: %d copiados, %d pulados.",
    snapName, copied, #skipped
  )
  addLog(summary, copied > 0 and "ok" or "warn")
  return summary
end

-- Etapa de verificacao: checa /init.lua, /nitro/boot.lua e /nitro/sys/ se a API permitir leitura
local function runVerify(nitro)
  addLog("Verificando arquivos do sistema...", "accent")
  local initData = safeRead(nitro, "/init.lua")
  local bootData = safeRead(nitro, "/nitro/boot.lua")
  local sysEntries = safeList(nitro, "/nitro/sys")

  if initData == nil and bootData == nil and sysEntries == nil then
    local msg = "Verificacao indisponivel: API restrita nao permite ler /init.lua nem /nitro."
    addLog(msg, "warn")
    addLog("Nenhum erro real reportado; verifique pelo sistema.", "dim")
    return msg
  end

  local targets = {}
  if initData ~= nil then
    table.insert(targets, { path = "/init.lua", data = initData })
  else
    addLog("Aviso: /init.lua bloqueado pela API.", "warn")
  end

  if bootData ~= nil or sysEntries ~= nil then
    table.insert(targets, { path = "/nitro/boot.lua", data = bootData })
  else
    addLog("Aviso: /nitro bloqueado pela API.", "warn")
  end

  if sysEntries then
    for _, raw in ipairs(sysEntries) do
      local clean, hadSlash = stripSlash(raw)
      if not hadSlash and clean ~= "" then
        local p = "/nitro/sys/" .. clean
        table.insert(targets, { path = p, data = safeRead(nitro, p) })
        nitro.pull(0.05)
      end
    end
  end

  local total = #targets
  local present = 0
  local missing = 0
  local empty = 0

  for _, item in ipairs(targets) do
    if item.data == nil then
      missing = missing + 1
      addLog("Faltando: " .. item.path, "err")
    elseif #item.data == 0 then
      empty = empty + 1
      addLog("Vazio: " .. item.path, "err")
    else
      present = present + 1
      addLog("OK (" .. tostring(#item.data) .. " B): " .. item.path, "ok")
    end
  end

  local summary = string.format(
    "Total: %d | Presentes: %d | Faltando: %d | Vazios: %d",
    total, present, missing, empty
  )
  addLog(summary, (missing > 0 or empty > 0) and "err" or "ok")
  return summary
end

-- Etapa de limpeza: apenas lista pastas antigas sem prometer exclusao
local function listOldSnapshots(nitro)
  local entries = safeList(nitro, SNAP_ROOT)
  if not entries then
    addLog("Nenhuma pasta em " .. SNAP_ROOT .. ".", "warn")
    return
  end
  local folders = {}
  for _, raw in ipairs(entries) do
    local clean = stripSlash(raw)
    if clean ~= "" then
      table.insert(folders, clean)
    end
  end
  table.sort(folders)

  if #folders <= KEEP_COUNT then
    addLog("Limpeza: apenas " .. tostring(#folders) .. " snapshots. Nada antigo.", "ok")
    return
  end

  local oldList = {}
  for i = 1, (#folders - KEEP_COUNT) do
    table.insert(oldList, folders[i])
  end

  addLog("Antigas (mantendo 3 recentes): " .. table.concat(oldList, ", "), "warn")
  addLog("API atual nao apaga arquivos; remova manualmente.", "dim")
end

-- Desenha botao com destaque se selecionado
local function drawBtn(nitro, x, y, label, active)
  local c = nitro.colors
  local fg = active and c.bg or c.text
  local bg = active and c.accent or c.panel
  nitro.put(x, y, label, fg, bg, #label)
end

return {
  title = "NitroSnap",
  w = 60,
  h = 20,

  body = function(self, nitro)
    local c = nitro.colors
    local ox, oy, iw, ih = getBounds(self)

    if not state.initDone then
      refreshLastSnap(nitro)
      state.initDone = true
    end

    -- Fundo interno da janela
    nitro.rect(ox, oy, iw, ih, c.bg)

    -- Cabecalho com nome do app e ultimo snapshot
    nitro.rect(ox, oy, iw, 2, c.panel)
    nitro.put(ox + 1, oy, "NitroSnap v1.0", c.accent, c.panel, 22)
    nitro.put(ox + 24, oy, "Ultimo: " .. state.lastSnap, c.text, c.panel, iw - 25)
    nitro.put(ox + 1, oy + 1, "Backup /cfg e /apps | Verificacao do sistema", c.dim, c.panel, iw - 2)

    -- Barra de botoes
    local btnY = oy + 3
    drawBtn(nitro, ox + 1, btnY, "[Verificar]", state.selBtn == 1)
    drawBtn(nitro, ox + 14, btnY, "[Snapshot]", state.selBtn == 2)
    drawBtn(nitro, ox + 26, btnY, "[Limpar antigos]", state.selBtn == 3)

    -- Area de log com rolagem
    local logY = oy + 5
    nitro.rect(ox, logY, iw, state.logH, c.panel)
    local maxScroll = #state.logs - state.logH
    if maxScroll < 0 then
      maxScroll = 0
    end
    if state.scroll > maxScroll then
      state.scroll = maxScroll
    end

    for row = 1, state.logH do
      local entry = state.logs[state.scroll + row]
      if entry then
        local col = c[entry.color] or c.text
        nitro.put(ox + 1, logY + row - 1, entry.text, col, c.panel, iw - 2)
      end
    end

    -- Rodape com atalhos de teclado
    nitro.put(ox + 1, oy + ih - 1, "Setas: rolar/selecionar | Enter: exec | Esc: sair", c.dim, c.bg, iw - 2)
  end,

  onKey = function(self, char, code, nitro)
    if code == 1 or char == 27 then
      return false
    end

    if code == 200 then
      if state.scroll > 0 then
        state.scroll = state.scroll - 1
      end
      return true
    elseif code == 208 then
      local maxScroll = #state.logs - state.logH
      if maxScroll < 0 then
        maxScroll = 0
      end
      if state.scroll < maxScroll then
        state.scroll = state.scroll + 1
      end
      return true
    end

    if code == 203 then
      state.selBtn = state.selBtn > 1 and (state.selBtn - 1) or 3
      return true
    elseif code == 205 then
      state.selBtn = state.selBtn < 3 and (state.selBtn + 1) or 1
      return true
    end

    if code == 28 or char == 13 or char == 10 then
      if state.selBtn == 1 then
        runVerify(nitro)
      elseif state.selBtn == 2 then
        runSnapshot(nitro)
      elseif state.selBtn == 3 then
        listOldSnapshots(nitro)
      end
      return true
    end

    return false
  end,

  onTouch = function(self, x, y, nitro)
    local ox, oy, iw, ih = getBounds(self)
    local rx, ry
    if x >= ox and x < ox + iw and y >= oy and y < oy + ih then
      rx = x - ox + 1
      ry = y - oy + 1
    else
      rx = x
      ry = y
    end

    if ry == 4 then
      if rx >= 2 and rx <= 12 then
        state.selBtn = 1
        runVerify(nitro)
        return true
      elseif rx >= 15 and rx <= 24 then
        state.selBtn = 2
        runSnapshot(nitro)
        return true
      elseif rx >= 27 and rx <= 42 then
        state.selBtn = 3
        listOldSnapshots(nitro)
        return true
      end
    end
    return false
  end,

  -- Os comandos compartilham o mesmo historico de log exibido na janela
  commands = {
    verifica = function(args, nitro)
      return runVerify(nitro)
    end,
    snapshot = function(args, nitro)
      return runSnapshot(nitro)
    end
  }
}
