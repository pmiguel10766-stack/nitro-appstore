-- name: Editor Lua + IA
-- desc: IDE Lua widescreen (Large) com tema Carbon neutro, Run hibrido (sandbox + validador) e Fix Erro

local MAX_PROMPT = 1000
local MAX_OUTPUT = 240
local MAX_FILE = 65536
local MAX_RUN_PRINTS = 60
local MAX_RUN_OPS = 80000
local NOTIFY_GAP = 10

local KW = {
  ["local"] = true, ["function"] = true, ["if"] = true, ["then"] = true,
  ["else"] = true, ["elseif"] = true, ["end"] = true, ["for"] = true,
  ["in"] = true, ["while"] = true, ["do"] = true, ["return"] = true,
  ["repeat"] = true, ["until"] = true, ["and"] = true, ["or"] = true,
  ["not"] = true, ["break"] = true,
}

local CONST = {
  ["true"] = true, ["false"] = true, ["nil"] = true,
}

local BUILTIN = {
  ["nitro"] = true, ["self"] = true, ["math"] = true, ["string"] = true,
  ["table"] = true, ["pcall"] = true, ["tostring"] = true, ["tonumber"] = true,
  ["type"] = true, ["pairs"] = true, ["ipairs"] = true, ["print"] = true,
  ["os"] = true, ["io"] = true, ["require"] = true,
}

local TAMANHOS = {
  { nome = "Grande",   w = 116, h = 34 },
  { nome = "Extra",    w = 136, h = 40 },
  { nome = "Compacta", w = 76,  h = 24 },
}

-- ================= UTILITARIOS UTF-8 E CORES =================

local function num(v, d)
  if type(v) == "table" then v = v.y or v.x or v[1] end
  if type(v) == "number" and v == v then return math.floor(v) end
  return d
end

local function ulen(s)
  if type(s) ~= "string" then return 0 end
  local _, n = string.gsub(s, "[^\128-\191]", "")
  return n
end

local function usub(s, maxChars)
  if type(s) ~= "string" or maxChars <= 0 then return "" end
  local count, i, len = 0, 1, #s
  while i <= len do
    local b = string.byte(s, i)
    local step = 1
    if b >= 240 then step = 4
    elseif b >= 224 then step = 3
    elseif b >= 192 then step = 2
    end
    if count + 1 > maxChars then
      return string.sub(s, 1, i - 1)
    end
    count = count + 1
    i = i + step
  end
  return s
end

local function utail(s, maxChars)
  local total = ulen(s)
  if total <= maxChars then return s end
  local skip = total - maxChars
  local count, i, len = 0, 1, #s
  while i <= len and count < skip do
    local b = string.byte(s, i)
    local step = 1
    if b >= 240 then step = 4
    elseif b >= 224 then step = 3
    elseif b >= 192 then step = 2
    end
    count = count + 1
    i = i + step
  end
  return string.sub(s, i)
end

local function padCenter(txt, w)
  local len = ulen(txt)
  if len >= w then return usub(txt, w) end
  local left = math.floor((w - len) / 2)
  local right = w - len - left
  return string.rep(" ", left) .. txt .. string.rep(" ", right)
end

local function copiarTabela(src)
  local dst = {}
  if type(src) ~= "table" then return dst end
  for k, v in pairs(src) do
    dst[k] = v
  end
  return dst
end

local function isNitro(t)
  return type(t) == "table" and (
    type(t.put) == "function" or
    type(t.rect) == "function" or
    type(t.colors) == "table" or
    type(t.ia) == "function" or
    type(t.writeFile) == "function"
  )
end

local function isEvent(t)
  return type(t) == "table" and not isNitro(t) and (t.x ~= nil or t.y ~= nil)
end

local function splitLinhas(txt)
  local out = {}
  if type(txt) ~= "string" then return { "" } end
  for l in string.gmatch(txt .. "\n", "([^\r\n]*)\r?\n") do
    out[#out + 1] = l
  end
  if #out == 0 then out[1] = "" end
  return out
end

local function extrairCodigoIA(txt)
  if type(txt) ~= "string" then return "" end
  local bloco = string.match(txt, "```[lL]?[uU]?[aA]?%s*\r?\n(.-)\r?\n```")
  if bloco and bloco ~= "" then
    return bloco
  end
  return txt
end

local function limparNome(nome)
  nome = tostring(nome or "script_ia.lua")
  nome = string.gsub(nome, "[^%w_%-%.]", "_")
  if nome == "" or nome == ".lua" then nome = "script_ia.lua" end
  if not string.match(nome, "%.lua$") then
    nome = nome .. ".lua"
  end
  return nome
end

local function wrapTexto(txt, maxW, maxLines)
  maxW = math.max(6, maxW)
  local linhas = {}
  local cur = ""
  local curLen = 0
  local i, len = 1, #txt
  while i <= len do
    local b = string.byte(txt, i)
    local step = 1
    if b >= 240 then step = 4
    elseif b >= 224 then step = 3
    elseif b >= 192 then step = 2
    end
    local ch = string.sub(txt, i, i + step - 1)
    if ch == "\n" then
      linhas[#linhas + 1] = cur
      cur = ""
      curLen = 0
    else
      cur = cur .. ch
      curLen = curLen + 1
      if curLen >= maxW then
        linhas[#linhas + 1] = cur
        cur = ""
        curLen = 0
      end
    end
    i = i + step
  end
  linhas[#linhas + 1] = cur
  if #linhas > maxLines then
    local slice = {}
    for k = #linhas - maxLines + 1, #linhas do
      slice[#slice + 1] = linhas[k]
    end
    return slice
  end
  return linhas
end

-- ================= PALETA DE TEMAS (CORES SOLIDAS, ZERO "TUDO AZUL") =================

local TEMAS = {
  {
    nome = "Carbon",
    bgDeep = 0x09090B, bg = 0x121216, panel = 0x1A1A20, surface = 0x272730,
    bar = 0x0D0D11, border = 0x3A3A46, gutter = 0x0F0F13, lineSel = 0x22222B,
    errRow = 0x3B161B, errRowSel = 0x521C24, errBg = 0x2E1115,
    text = 0xF4F4F5, dim = 0x9CA3AF, white = 0xFFFFFF, darkText = 0x09090B,
    accent = 0xA855F7, accent2 = 0xEC4899, ok = 0x22C55E, warn = 0xF59E0B, err = 0xEF4444,
    synKw = 0xF472B6, synConst = 0xFB923C, synFn = 0x38BDF8, synApi = 0x34D399,
    synStr = 0xA3E635, synNum = 0xFBBF24, synComment = 0x71717A, synOp = 0xE4E4E7, synPunct = 0xC084FC,
  },
  {
    nome = "Emerald",
    bgDeep = 0x070B09, bg = 0x0E1512, panel = 0x15201B, surface = 0x203029,
    bar = 0x09100D, border = 0x314A3F, gutter = 0x0B120F, lineSel = 0x1A2922,
    errRow = 0x3D1518, errRowSel = 0x541B20, errBg = 0x2C1013,
    text = 0xECFDF5, dim = 0x86A698, white = 0xFFFFFF, darkText = 0x070B09,
    accent = 0x10B981, accent2 = 0xF59E0B, ok = 0x34D399, warn = 0xFBBF24, err = 0xF87171,
    synKw = 0x34D399, synConst = 0xFBBF24, synFn = 0x67E8F9, synApi = 0xA7F3D0,
    synStr = 0xFDE047, synNum = 0xFB923C, synComment = 0x647D72, synOp = 0xD1FAE5, synPunct = 0x5EEAD4,
  },
  {
    nome = "Dracula",
    bgDeep = 0x16171F, bg = 0x1E1F29, panel = 0x282A36, surface = 0x36394A,
    bar = 0x191A23, border = 0x4D5166, gutter = 0x1B1C25, lineSel = 0x303344,
    errRow = 0x471D26, errRowSel = 0x5E2430, errBg = 0x33161D,
    text = 0xF8F8F2, dim = 0x8E93AD, white = 0xFFFFFF, darkText = 0x16171F,
    accent = 0xBD93F9, accent2 = 0xFF79C6, ok = 0x50FA7B, warn = 0xFFB86C, err = 0xFF5555,
    synKw = 0xFF79C6, synConst = 0xBD93F9, synFn = 0x50FA7B, synApi = 0x8BE9FD,
    synStr = 0xF1FA8C, synNum = 0xBD93F9, synComment = 0x6272A4, synOp = 0xFF79C6, synPunct = 0xF8F8F2,
  },
  {
    nome = "Nitro",
    nativo = true,
  },
}

-- ================= ESTADO DO APP =================

local app = {
  title = "Editor Lua + IA",
  w = 116,
  h = 34,
  sizeIdx = 1,
  arquivo = "script_ia.lua",
  modificado = false,
  temaIdx = 1,
  linhas = {
    "-- App Nitro OS",
    "local app = { title = 'Novo App', w = 48, h = 16 }",
    "",
    "function app:body(nitro)",
    "  nitro.put(self.x + 2, self.y + 1, 'Ola Nitro OS', nitro.colors.text)",
    "end",
    "",
    "return app",
  },
  cursorY = 1,
  scrollY = 0,
  erroLinha = nil,
  erroMsg = nil,
  erroTipo = nil,
  prompt = "cria um app simples que mostra RAM e energia",
  modoDigitar = "codigo", -- codigo | editar | prompt | nome
  iaModo = "gerar",       -- gerar | corrigir | explicar
  iaOcupado = false,
  ultimoMs = 0,
  output = {
    "[SYS] IDE Lua + IA Large (116x34) pronta.",
    "[TIP] [R]Run  [F]Fix Erro  [G]Gerar  [K]Fix  [T]Tema  [Z]Janela",
  },
  scrollOut = 0,
  ultimaRespostaIA = "",
  ultimoNotify = 0,
  -- Estado interno de render e hitboxes
  _nitro = nil,
  _ox = 0,
  _oy = 0,
  _w = 116,
  _h = 34,
  _bodyH = 24,
  _hits = {},
  _coordMode = nil,
  _lastTouch = "nenhum",
}

local function tema(nitro)
  local preset = TEMAS[app.temaIdx] or TEMAS[1]
  if not preset.nativo then
    return preset
  end
  local c = (nitro and nitro.colors) or {}
  local bg    = c.bg or 0x121216
  local panel = c.panel or 0x1C1C22
  local bar   = c.barbg or 0x0C0C10
  local text  = c.text or 0xF0F0F5
  local dim   = c.dim or 0x9090A0
  local acc   = c.accent or 0x2F81F7
  local ok    = c.ok or 0x2EA043
  local warn  = c.warn or 0xD29922
  local err   = c.err or 0xF85149
  return {
    nome = "Nitro",
    bgDeep = bar, bg = bg, panel = panel, surface = panel,
    bar = bar, border = dim, gutter = bar, lineSel = panel,
    errRow = 0x3D161A, errRowSel = 0x541D23, errBg = 0x2B1013,
    text = text, dim = dim, white = 0xFFFFFF, darkText = bar,
    accent = acc, accent2 = warn, ok = ok, warn = warn, err = err,
    synKw = acc, synConst = warn, synFn = text, synApi = ok,
    synStr = warn, synNum = warn, synComment = dim, synOp = dim, synPunct = text,
  }
end

local function agora(nitro)
  if nitro and type(nitro.uptime) == "function" then
    local ok, v = pcall(nitro.uptime)
    if ok and type(v) == "number" and v == v then return v end
  end
  return 0
end

local function avisar(nitro, msg, tipo)
  if not nitro or type(nitro.notify) ~= "function" then return end
  local t = agora(nitro)
  if t - app.ultimoNotify < NOTIFY_GAP then return end
  app.ultimoNotify = t
  pcall(nitro.notify, string.sub(tostring(msg), 1, 40), tipo or "ok")
end

local function pushOut(linha)
  for l in string.gmatch(tostring(linha) .. "\n", "([^\r\n]*)\r?\n") do
    if l ~= "" then
      app.output[#app.output + 1] = l
      if #app.output > MAX_OUTPUT then
        table.remove(app.output, 1)
      end
    end
  end
  local vis = (app._h >= 30) and 7 or ((app._h >= 21) and 5 or 4)
  app.scrollOut = math.max(0, #app.output - vis)
end

local function trocarTema()
  app.temaIdx = (app.temaIdx % #TEMAS) + 1
  pushOut("[SYS] Tema alterado para: " .. TEMAS[app.temaIdx].nome)
end

local function alternarTamanho(selfRef)
  app.sizeIdx = (app.sizeIdx % #TAMANHOS) + 1
  local sz = TAMANHOS[app.sizeIdx]
  app.w = sz.w
  app.h = sz.h
  if type(selfRef) == "table" and not isNitro(selfRef) then
    selfRef.w = sz.w
    selfRef.h = sz.h
  end
  pushOut(string.format("[SYS] Janela: %s (%dx%d)", sz.nome, sz.w, sz.h))
end

local function limparErro()
  app.erroLinha = nil
  app.erroMsg = nil
  app.erroTipo = nil
end

local function pularParaErro(ln, msg, tipo)
  app.erroMsg = (msg and msg ~= "") and msg or "Erro desconhecido"
  app.erroTipo = tipo or "sintaxe"
  if not ln then
    app.erroLinha = nil
    return nil
  end
  local total = math.max(1, #app.linhas)
  ln = math.max(1, math.min(math.floor(ln), total))
  app.erroLinha = ln
  app.cursorY = ln
  local viewH = math.max(1, app._bodyH or 20)
  if ln <= app.scrollY or ln > app.scrollY + viewH then
    local alvo = ln - math.max(1, math.floor(viewH / 2))
    local maxScroll = math.max(0, total - viewH)
    app.scrollY = math.max(0, math.min(alvo, maxScroll))
  end
  return ln
end

local function extrairErroLinha(errStr, nomeArq)
  local s = tostring(errStr or "")
  local ln = nil
  if nomeArq and nomeArq ~= "" then
    local esc = string.gsub(nomeArq, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    ln = tonumber(string.match(s, esc .. ":(%d+)"))
  end
  if not ln then ln = tonumber(string.match(s, ":(%d+):")) end
  if not ln then ln = tonumber(string.match(s, "line (%d+)")) end
  local msg = string.match(s, ":%d+:%s*(.+)$") or s
  msg = string.gsub(msg, "[\r\n]+", " ")
  return ln, msg
end

-- ================= VALIDADOR ESTATICO LUA (FALLBACK SEM LOAD) =================

local function validarCodigoLua(linhas)
  local pares = { ["("] = ")", ["["] = "]", ["{"] = "}" }
  local fechaParaAbre = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
  local pilhaDel = {}
  local pilhaBlk = {}
  local emBlocoCom = false
  local emLongStr = false
  local temBody = false
  local temReturn = false
  local esperaDo = false

  for lnIdx = 1, #linhas do
    local s = linhas[lnIdx] or ""
    local i, n = 1, #s
    while i <= n do
      if emBlocoCom then
        local fim = string.find(s, "]]", i, true)
        if fim then
          emBlocoCom = false
          i = fim + 2
        else
          break
        end
      elseif emLongStr then
        local fim = string.find(s, "]]", i, true)
        if fim then
          emLongStr = false
          i = fim + 2
        else
          break
        end
      else
        local rest = string.sub(s, i)
        if string.sub(rest, 1, 4) == "--[[" then
          emBlocoCom = true
          i = i + 4
        elseif string.sub(rest, 1, 2) == "--" then
          break
        elseif string.sub(rest, 1, 2) == "[[" then
          emLongStr = true
          i = i + 2
        else
          local ch = string.sub(s, i, i)
          if ch == "'" or ch == '"' then
            local j = i + 1
            local fechou = false
            while j <= n do
              local cj = string.sub(s, j, j)
              if cj == "\\" then
                j = j + 2
              elseif cj == ch then
                fechou = true
                break
              else
                j = j + 1
              end
            end
            if not fechou then
              return false, lnIdx, "String nao fechada (" .. ch .. ")"
            end
            i = j + 1
          elseif pares[ch] then
            pilhaDel[#pilhaDel + 1] = { ch = ch, ln = lnIdx }
            i = i + 1
          elseif fechaParaAbre[ch] then
            local topo = pilhaDel[#pilhaDel]
            if not topo or topo.ch ~= fechaParaAbre[ch] then
              return false, lnIdx, "Delimitador '" .. ch .. "' inesperado"
            end
            pilhaDel[#pilhaDel] = nil
            i = i + 1
          elseif string.match(ch, "[%a_]") then
            local tok = string.match(rest, "^[%a_][%w_]*")
            local prevCh = (i > 1) and string.sub(s, i - 1, i - 1) or ""
            local ehCampo = (prevCh == "." or prevCh == ":")
            if tok == "body" and ehCampo then
              temBody = true
            end
            if not ehCampo then
              if tok == "return" then
                temReturn = true
              elseif tok == "function" or tok == "if" then
                pilhaBlk[#pilhaBlk + 1] = { tok = tok, ln = lnIdx }
              elseif tok == "for" or tok == "while" then
                pilhaBlk[#pilhaBlk + 1] = { tok = tok, ln = lnIdx }
                esperaDo = true
              elseif tok == "do" then
                if esperaDo then
                  esperaDo = false
                else
                  pilhaBlk[#pilhaBlk + 1] = { tok = "do", ln = lnIdx }
                end
              elseif tok == "repeat" then
                pilhaBlk[#pilhaBlk + 1] = { tok = "repeat", ln = lnIdx }
              elseif tok == "until" then
                local topo = pilhaBlk[#pilhaBlk]
                if not topo or topo.tok ~= "repeat" then
                  return false, lnIdx, "'until' sem 'repeat' correspondente"
                end
                pilhaBlk[#pilhaBlk] = nil
              elseif tok == "end" then
                local topo = pilhaBlk[#pilhaBlk]
                if not topo then
                  return false, lnIdx, "'end' sobrando (sem bloco aberto)"
                end
                if topo.tok == "repeat" then
                  return false, lnIdx, "Esperado 'until' para fechar 'repeat' da linha " .. topo.ln
                end
                pilhaBlk[#pilhaBlk] = nil
              end
            end
            i = i + #tok
          else
            i = i + 1
          end
        end
      end
    end
  end

  if emLongStr then
    return false, #linhas, "String longa '[[' nao fechada"
  end
  if #pilhaDel > 0 then
    local d = pilhaDel[#pilhaDel]
    return false, d.ln, "Falta fechar '" .. pares[d.ch] .. "' aberto na linha " .. d.ln
  end
  if #pilhaBlk > 0 then
    local b = pilhaBlk[#pilhaBlk]
    local fecha = (b.tok == "repeat") and "until" or "end"
    return false, b.ln, "Falta '" .. fecha .. "' para fechar '" .. b.tok .. "' da linha " .. b.ln
  end

  return true, nil, nil, { temBody = temBody, temReturn = temReturn }
end

-- ================= EXECUCAO EM SANDBOX (RUN HIBRIDO) =================

local function coletarResultados(ok, ...)
  local n = select("#", ...)
  local res = {}
  for i = 1, n do
    res[i] = select(i, ...)
  end
  return ok, n, res
end

local function compilarSandbox(codigo, nomeChunk, env)
  if type(setfenv) == "function" and type(loadstring) == "function" then
    local fn, err = loadstring(codigo, nomeChunk)
    if not fn then return nil, err, true end
    setfenv(fn, env)
    return fn, nil, true
  elseif type(load) == "function" then
    local fn, err = load(codigo, nomeChunk, "t", env)
    return fn, err, true
  end
  return nil, nil, false
end

local function criarSandbox(nitro, estadoRun)
  local env = {
    _VERSION = _VERSION,
    assert = assert,
    error = error,
    ipairs = ipairs,
    next = next,
    pairs = pairs,
    pcall = pcall,
    xpcall = xpcall,
    select = select,
    tonumber = tonumber,
    tostring = tostring,
    type = type,
    unpack = unpack or (table and table.unpack),
    math = copiarTabela(math),
    string = copiarTabela(string),
    table = copiarTabela(table),
  }

  env.print = function(...)
    if estadoRun.prints >= MAX_RUN_PRINTS then
      if not estadoRun.truncado then
        estadoRun.truncado = true
        pushOut("[WARN] Limite de " .. MAX_RUN_PRINTS .. " prints atingido.")
      end
      return
    end
    local n = select("#", ...)
    local partes = {}
    for i = 1, n do
      partes[i] = tostring(select(i, ...))
    end
    local msg = table.concat(partes, "  ")
    if #msg > 240 then
      msg = string.sub(msg, 1, 237) .. "..."
    end
    estadoRun.prints = estadoRun.prints + 1
    pushOut("[RUN] " .. (msg ~= "" and msg or "(vazio)"))
  end

  env.nitro = {
    colors = copiarTabela((nitro and nitro.colors) or {
      bg = 0x121216, panel = 0x1A1A20, barbg = 0x0D0D11,
      text = 0xF4F4F5, dim = 0x9CA3AF, accent = 0xA855F7,
      ok = 0x22C55E, warn = 0xF59E0B, err = 0xEF4444,
    }),
    uptime = function() return agora(nitro) end,
    put = function() end,
    rect = function() end,
    notify = function(msg)
      env.print("[notify]", tostring(msg))
    end,
  }

  env._G = env
  return env
end

local function executarCodigo(nitro)
  limparErro()
  local codigo = table.concat(app.linhas, "\n")
  local nomeArq = limparNome(app.arquivo)
  local nomeChunk = "=" .. nomeArq
  local estadoRun = { prints = 0, truncado = false }
  local env = criarSandbox(nitro, estadoRun)

  local t0 = agora(nitro)
  local fn, errComp, temCompilador = compilarSandbox(codigo, nomeChunk, env)

  -- Fallback automatico quando a sandbox do Nitro OS bloqueia load/loadstring
  if not temCompilador then
    pushOut("[SYS] Validando " .. nomeArq .. " (sandbox sem load)...")
    local okVal, lnErr, msgErr, info = validarCodigoLua(app.linhas)
    local dt = agora(nitro) - t0
    app.ultimoMs = math.max(0, math.floor(dt * 1000))

    if not okVal then
      pularParaErro(lnErr, msgErr, "sintaxe")
      pushOut(string.format("[ERR] Ln %d: %s", lnErr or 1, tostring(msgErr)))
      pushOut("[TIP] Toque em 'Fix Erro' ou [F] para a IA corrigir.")
      avisar(nitro, "Erro na linha " .. tostring(lnErr or 1), "err")
      return false
    end

    local resumo = (info.temBody and info.temReturn)
      and "estrutura de App Nitro OK"
      or "sintaxe Lua OK"
    pushOut(string.format("[OK %dms] Validador: %s (%d linhas).", app.ultimoMs, resumo, #app.linhas))
    pushOut("[TIP] Salve em /apps para rodar o app nativo no Nitro OS.")
    avisar(nitro, "Sintaxe OK (" .. #app.linhas .. " linhas)", "ok")
    return true
  end

  pushOut("[SYS] Executando " .. nomeArq .. " em sandbox...")
  if not fn then
    local ln, msg = extrairErroLinha(errComp, nomeArq)
    local lnErr = pularParaErro(ln, msg, "sintaxe")
    pushOut("[ERR] Sintaxe: " .. tostring(errComp))
    pushOut("[TIP] Toque em 'Fix Erro' ou pressione [F] para a IA corrigir.")
    avisar(nitro, lnErr and ("Erro sintaxe Ln " .. lnErr) or "Erro de sintaxe Lua", "err")
    return false
  end

  local hookAtivo = false
  if type(debug) == "table" and type(debug.sethook) == "function" then
    hookAtivo = pcall(debug.sethook, function()
      pcall(debug.sethook)
      error("Limite de instrucoes excedido (loop infinito)", 1)
    end, "", MAX_RUN_OPS)
  end

  local okExec, nRet, rets = coletarResultados(pcall(fn))
  if hookAtivo then
    pcall(debug.sethook)
  end

  local dt = agora(nitro) - t0
  app.ultimoMs = math.max(0, math.floor(dt * 1000))

  if not okExec then
    local ln, msg = extrairErroLinha(rets[1], nomeArq)
    local lnErr = pularParaErro(ln, msg, "runtime")
    pushOut("[ERR] Runtime: " .. tostring(rets[1]))
    pushOut("[TIP] Toque em 'Fix Erro' ou pressione [F] para a IA corrigir.")
    avisar(nitro, lnErr and ("Erro runtime Ln " .. lnErr) or "Erro ao executar Lua", "err")
    return false
  end

  if nRet > 0 and rets[1] ~= nil then
    local v1 = rets[1]
    if type(v1) == "table" and (type(v1.body) == "function" or v1.title ~= nil) then
      local flags = {}
      if type(v1.body) == "function" then flags[#flags + 1] = "body" end
      if type(v1.onKey) == "function" then flags[#flags + 1] = "onKey" end
      if type(v1.onTouch) == "function" then flags[#flags + 1] = "onTouch" end
      local infoFlags = (#flags > 0) and (" [" .. table.concat(flags, ",") .. "]") or ""
      pushOut(string.format("[RET] App '%s'%s", tostring(v1.title or "sem titulo"), infoFlags))
    else
      local vals = {}
      for i = 1, math.min(nRet, 4) do
        vals[i] = tostring(rets[i])
      end
      pushOut("[RET] " .. table.concat(vals, ", "))
    end
  end

  pushOut(string.format("[OK %dms] Execucao concluida (%d print%s).",
    app.ultimoMs, estadoRun.prints, estadoRun.prints == 1 and "" or "s"))
  avisar(nitro, "Run OK (" .. app.ultimoMs .. "ms)", "ok")
  return true
end

-- ================= ACOES DE IA E ARQUIVOS =================

local function trechoCodigoParaPrompt(maxLen, linhaFoco)
  local completo = table.concat(app.linhas, "\n")
  if #completo <= maxLen then
    return completo
  end
  if not linhaFoco or linhaFoco < 1 or linhaFoco > #app.linhas then
    return string.sub(completo, 1, maxLen)
  end

  local ini, fim = linhaFoco, linhaFoco
  local total = #app.linhas
  local acc = #(app.linhas[linhaFoco] or "") + 24

  while (ini > 1 or fim < total) and acc < maxLen do
    local mudou = false
    if ini > 1 then
      local sz = #(app.linhas[ini - 1] or "") + 1
      if acc + sz <= maxLen then
        ini = ini - 1
        acc = acc + sz
        mudou = true
      end
    end
    if fim < total then
      local sz = #(app.linhas[fim + 1] or "") + 1
      if acc + sz <= maxLen then
        fim = fim + 1
        acc = acc + sz
        mudou = true
      end
    end
    if not mudou then break end
  end

  local partes = {}
  if ini > 1 or fim < total then
    partes[#partes + 1] = string.format("-- trecho linhas %d..%d", ini, fim)
  end
  for i = ini, fim do
    partes[#partes + 1] = app.linhas[i] or ""
  end
  return string.sub(table.concat(partes, "\n"), 1, maxLen)
end

local function montarPrompt(comContextoErro)
  local base = ""
  if app.iaModo == "corrigir" then
    local usarErro = (comContextoErro == true) or (app.erroMsg ~= nil)
    if usarErro and app.erroMsg then
      local msgCurta = string.sub(tostring(app.erroMsg), 1, 160)
      local tipoTxt = app.erroTipo and (" de " .. app.erroTipo) or ""
      local cabecalho
      if app.erroLinha then
        cabecalho = string.format(
          "Corrige o erro%s na linha %d (%s) neste Lua para Nitro OS. Retorne o codigo corrigido:\n",
          tipoTxt, app.erroLinha, msgCurta
        )
      else
        cabecalho = string.format(
          "Corrige o erro%s (%s) neste Lua para Nitro OS. Retorne o codigo corrigido:\n",
          tipoTxt, msgCurta
        )
      end
      local disp = math.max(80, MAX_PROMPT - #cabecalho)
      base = cabecalho .. trechoCodigoParaPrompt(disp, app.erroLinha)
    else
      local cabecalho = "Corrige bugs e sandbox Nitro OS neste Lua:\n"
      base = cabecalho .. trechoCodigoParaPrompt(MAX_PROMPT - #cabecalho, app.cursorY)
    end
  elseif app.iaModo == "explicar" then
    local cabecalho = "Resume em 3 linhas o que este Lua faz:\n"
    base = cabecalho .. trechoCodigoParaPrompt(MAX_PROMPT - #cabecalho, app.cursorY)
  else
    base = "Gera um app Lua curto para Nitro OS (API nitro):\n" .. app.prompt
  end
  if #base > MAX_PROMPT then
    base = string.sub(base, 1, MAX_PROMPT)
  end
  return base
end

local function chamarIA(nitro, comContextoErro)
  if app.iaOcupado then
    pushOut("[WARN] 1 pedido por vez: aguarde a IA.")
    return
  end
  if not nitro or type(nitro.ia) ~= "function" then
    pushOut("[ERR] nitro.ia indisponivel neste ambiente.")
    return
  end

  app.iaOcupado = true
  local t0 = agora(nitro)
  local promptFinal = montarPrompt(comContextoErro)
  if comContextoErro and app.erroLinha then
    pushOut(string.format("[IA:fix] Corrigindo erro da Ln %d (%d chars)...", app.erroLinha, #promptFinal))
  else
    pushOut(string.format("[IA:%s] Enviando (%d chars)...", app.iaModo, #promptFinal))
  end

  local ok, resp = pcall(nitro.ia, promptFinal)
  local dt = agora(nitro) - t0
  app.iaOcupado = false
  app.ultimoMs = math.max(0, math.floor(dt * 1000))

  if not ok then
    pushOut("[ERR] Falha nitro.ia: " .. tostring(resp))
    avisar(nitro, "Erro na Nitro IA", "err")
    return
  end

  resp = tostring(resp or "")
  if #resp > 8192 then
    resp = string.sub(resp, 1, 8192)
  end
  app.ultimaRespostaIA = resp

  pushOut(string.format("[OK %dms] Resposta (%d bytes):", app.ultimoMs, #resp))
  pushOut(string.sub(resp, 1, 320))

  if app.iaModo == "gerar" and #resp > 0 then
    app.linhas = splitLinhas(extrairCodigoIA(resp))
    app.cursorY = 1
    app.scrollY = 0
    app.modificado = true
    limparErro()
    pushOut("[SYS] Codigo inserido no editor.")
  elseif app.iaModo == "corrigir" and #resp > 0 then
    pushOut("[TIP] Toque em 'Aplicar Codigo' ou pressione [A] para aplicar.")
  end
  avisar(nitro, "IA respondeu em " .. app.ultimoMs .. "ms", "ok")
end

local function corrigirErroComIA(nitro)
  if not app.erroMsg then
    pushOut("[WARN] Nenhum erro do Run ativo para corrigir.")
    return
  end
  app.modoDigitar = "codigo"
  app.iaModo = "corrigir"
  chamarIA(nitro, true)
end

local function aplicarRespostaIA()
  if app.ultimaRespostaIA == "" then
    pushOut("[WARN] Nenhuma resposta da IA para aplicar.")
    return
  end
  app.linhas = splitLinhas(extrairCodigoIA(app.ultimaRespostaIA))
  app.cursorY = 1
  app.scrollY = 0
  app.modificado = true
  limparErro()
  pushOut("[SYS] Resposta da IA aplicada ao editor.")
end

local function salvarDownload(nitro)
  local nome = limparNome(app.arquivo)
  local caminho = "/Download/" .. nome
  local texto = table.concat(app.linhas, "\n")
  if #texto > MAX_FILE then
    pushOut("[ERR] Limite de 64 KB excedido.")
    return
  end
  if not nitro or type(nitro.writeFile) ~= "function" then
    pushOut("[ERR] nitro.writeFile indisponivel.")
    return
  end
  local ok, err = pcall(nitro.writeFile, caminho, texto)
  if ok then
    app.modificado = false
    pushOut("[SAVE] Gravado em " .. caminho)
    avisar(nitro, "Salvo em /Download/" .. nome, "ok")
  else
    pushOut("[ERR] /Download: " .. tostring(err))
  end
end

local function salvarApps(nitro)
  local nome = limparNome(app.arquivo)
  local caminho = "/apps/" .. nome
  local texto = table.concat(app.linhas, "\n")
  if #texto > MAX_FILE then
    pushOut("[ERR] Limite de 64 KB excedido.")
    return
  end
  if nitro and type(nitro.files) == "table" and type(nitro.files.create) == "function" then
    local ok, err = pcall(nitro.files.create, caminho, texto)
    if ok then
      app.modificado = false
      pushOut("[SAVE] Solicitado em " .. caminho .. " (permissao)")
      avisar(nitro, "Salvar em /apps/" .. nome, "ok")
      return
    end
    pushOut("[ERR] /apps: " .. tostring(err))
  else
    pushOut("[ERR] nitro.files.create indisponivel.")
  end
end

local function carregarDownload(nitro)
  local caminho = "/Download/" .. limparNome(app.arquivo)
  if not nitro or type(nitro.readFile) ~= "function" then
    pushOut("[ERR] nitro.readFile indisponivel.")
    return
  end
  local ok, txt = pcall(nitro.readFile, caminho)
  if ok and type(txt) == "string" then
    app.linhas = splitLinhas(txt)
    app.cursorY = 1
    app.scrollY = 0
    app.modificado = false
    limparErro()
    pushOut("[LOAD] Carregado " .. caminho)
  else
    pushOut("[ERR] Nao leu " .. caminho)
  end
end

local function inserirNovaLinha()
  table.insert(app.linhas, app.cursorY + 1, "")
  if app.erroLinha and app.erroLinha > app.cursorY then
    app.erroLinha = app.erroLinha + 1
  end
  app.cursorY = app.cursorY + 1
  if app.cursorY > app.scrollY + app._bodyH then
    app.scrollY = math.max(0, app.cursorY - app._bodyH)
  end
  app.modificado = true
  app.modoDigitar = "editar"
end

local function removerLinhaAtual()
  if #app.linhas <= 1 then
    app.linhas[1] = ""
    app.modificado = true
    limparErro()
    return
  end
  if app.erroLinha == app.cursorY then
    limparErro()
  elseif app.erroLinha and app.erroLinha > app.cursorY then
    app.erroLinha = app.erroLinha - 1
  end
  table.remove(app.linhas, app.cursorY)
  if app.cursorY > #app.linhas then app.cursorY = #app.linhas end
  if app.scrollY > math.max(0, #app.linhas - app._bodyH) then
    app.scrollY = math.max(0, #app.linhas - app._bodyH)
  end
  app.modificado = true
end

-- ================= MOTOR DE UI E SINTAXE =================

local function addHit(rx, ry, rw, rh, fn)
  if rw <= 0 or rh <= 0 then return end
  app._hits[#app._hits + 1] = {
    x1 = rx,
    y1 = ry,
    x2 = rx + rw - 1,
    y2 = ry + rh - 1,
    fn = fn,
  }
end

local function drawBtn(nitro, ox, oy, rx, ry, w, label, fg, bg, fn)
  if w <= 0 then return end
  nitro.rect(ox + rx, oy + ry, w, 1, bg)
  nitro.put(ox + rx, oy + ry, padCenter(label, w), fg, bg)
  addHit(rx, ry, w, 1, fn)
end

local function desenharLinhaLua(nitro, x, y, maxW, linha, bg, T, comCursor)
  local i = 1
  local len = #linha
  local col = 0
  local prevPunct = ""

  while i <= len and col < maxW do
    local seg, cor
    local rest = string.sub(linha, i)

    if string.sub(rest, 1, 2) == "--" then
      seg = rest
      cor = T.synComment
      prevPunct = ""
    else
      local c1 = string.sub(rest, 1, 1)
      if c1 == '"' or c1 == "'" then
        local j = 2
        while j <= #rest do
          local cj = string.sub(rest, j, j)
          if cj == "\\" then
            j = j + 2
          elseif cj == c1 then
            break
          else
            j = j + 1
          end
        end
        seg = string.sub(rest, 1, j)
        cor = T.synStr
        prevPunct = ""
      elseif string.match(c1, "%s") then
        seg = string.match(rest, "^%s+")
        cor = T.text
      elseif string.match(c1, "[%a_]") then
        seg = string.match(rest, "^[%a_][%w_]*")
        local after = string.sub(rest, #seg + 1)
        if KW[seg] then
          cor = T.synKw
        elseif CONST[seg] then
          cor = T.synConst
        elseif BUILTIN[seg] then
          cor = T.synApi
        elseif string.match(after, "^%s*[%(%{]") or prevPunct == ":" then
          cor = T.synFn
        else
          cor = T.text
        end
        prevPunct = ""
      elseif string.match(c1, "%d") then
        seg = string.match(rest, "^0[xX]%x+") or string.match(rest, "^%d+%.?%d*")
        cor = T.synNum
        prevPunct = ""
      elseif string.find("()[]{}", c1, 1, true) then
        seg = c1
        cor = T.synPunct
        prevPunct = c1
      else
        local b = string.byte(rest, 1)
        local step = 1
        if b >= 240 then step = 4
        elseif b >= 224 then step = 3
        elseif b >= 192 then step = 2
        end
        seg = string.sub(rest, 1, step)
        cor = T.synOp
        prevPunct = seg
      end
    end

    if not seg or #seg == 0 then
      seg = string.sub(linha, i, i)
      cor = T.text
    end

    local drawSeg = usub(seg, maxW - col)
    nitro.put(x + col, y, drawSeg, cor, bg)
    col = col + ulen(drawSeg)
    i = i + #seg
  end

  if comCursor and col < maxW then
    nitro.put(x + col, y, "█", T.warn, bg)
  end
end

local function desenharLinhaOutput(nitro, x, y, maxW, linha, T)
  local tag, resto = string.match(linha, "^(%[[^%]]+%])%s*(.*)$")
  if tag then
    local tagCor = T.accent
    local tagBg = T.surface
    local txtCor = T.text

    if string.find(tag, "ERR", 1, true) then
      tagCor = T.white
      tagBg = T.err
      txtCor = T.err
    elseif string.find(tag, "WARN", 1, true) then
      tagCor = T.darkText
      tagBg = T.warn
      txtCor = T.warn
    elseif string.find(tag, "RUN", 1, true) then
      tagCor = T.darkText
      tagBg = T.synFn
      txtCor = T.white
    elseif string.find(tag, "RET", 1, true) then
      tagCor = T.white
      tagBg = T.accent2
      txtCor = T.text
    elseif string.find(tag, "OK", 1, true) or string.find(tag, "SAVE", 1, true) or string.find(tag, "LOAD", 1, true) then
      tagCor = T.darkText
      tagBg = T.ok
      txtCor = T.text
    elseif string.find(tag, "IA:", 1, true) then
      tagCor = T.white
      tagBg = T.accent
    elseif string.find(tag, "TIP", 1, true) then
      tagCor = T.dim
      tagBg = T.panel
      txtCor = T.dim
    end

    local tagStr = " " .. tag .. " "
    local tagW = ulen(tagStr)
    if tagW < maxW then
      nitro.put(x, y, tagStr, tagCor, tagBg)
      if resto ~= "" then
        nitro.put(x + tagW + 1, y, usub(resto, maxW - tagW - 1), txtCor, T.bgDeep)
      end
      return
    end
  end

  nitro.put(x, y, "│ ", T.border, T.bgDeep)
  nitro.put(x + 2, y, usub(linha, math.max(0, maxW - 2)), T.text, T.bgDeep)
end

-- ================= RENDERIZACAO PRINCIPAL =================

function app:body(nitro)
  local T = tema(nitro)
  local ox = num(self.x, 0)
  local oy = num(self.y, 0)
  local w = math.max(44, num(self.w, app.w))
  local h = math.max(16, num(self.h, app.h))

  app._nitro = nitro
  app._ox = ox
  app._oy = oy
  app._w = w
  app._h = h
  app._hits = {}

  local topH = 2
  local outH = (h >= 30) and 8 or ((h >= 21) and 6 or 5)
  local bodyY = topH
  local bodyH = math.max(8, h - topH - outH)
  local outY = h - outH
  app._bodyH = bodyH

  local aiW = math.min(36, math.max(22, math.floor(w * 0.30)))
  local sepX = w - aiW - 1
  local codeW = math.max(20, sepX)
  local aiX = sepX + 1
  local temErro = (app.erroMsg ~= nil)
  local selfRef = self

  -- Fundo base
  nitro.rect(ox, oy, w, h, T.bg)

  -- ================= BARRA SUPERIOR (ry = 0) =================
  nitro.rect(ox, oy, w, 1, T.bar)

  local brandW = (w >= 64) and 9 or 0
  if brandW > 0 then
    nitro.rect(ox, oy, brandW, 1, T.surface)
    nitro.put(ox, oy, "▌", T.accent, T.surface)
    nitro.put(ox + 1, oy, "✦LUA+IA ", T.white, T.surface)
  end

  -- Botoes responsivos alinhados a direita: [▶ Run] [⤢ Tela] [◐ Tema] [↓ Load] [✓ /DL] [★ /apps]
  local compact = (w < 60)
  local appsW = compact and 7 or 9
  local dlW   = compact and 5 or 7
  local loadW = compact and 5 or 7
  local temaW = (w >= 86) and 7 or 3
  local sizeW = (w >= 96) and 7 or 3
  local runW  = compact and 6 or 7

  local appsX = w - appsW
  local dlX   = appsX - dlW - 1
  local loadX = dlX - loadW - 1
  local temaX = loadX - temaW - 1
  local sizeX = temaX - sizeW - 1
  local runX  = sizeX - runW - 1

  drawBtn(nitro, ox, oy, runX, 0, runW, compact and "▶Run" or "▶ Run", T.darkText, T.ok, function(n)
    app.modoDigitar = "codigo"
    executarCodigo(n)
  end)
  drawBtn(nitro, ox, oy, sizeX, 0, sizeW, (sizeW >= 7) and "⤢Tela" or "⤢", T.warn, T.surface, function()
    alternarTamanho(selfRef)
  end)
  drawBtn(nitro, ox, oy, temaX, 0, temaW, (temaW >= 7) and "◐Tema" or "◐", T.accent2, T.surface, function()
    trocarTema()
  end)
  drawBtn(nitro, ox, oy, loadX, 0, loadW, compact and "↓Ld" or "↓ Load", T.text, T.surface, function(n)
    carregarDownload(n)
  end)
  drawBtn(nitro, ox, oy, dlX, 0, dlW, compact and "✓/DL" or "✓ /DL", T.ok, T.surface, function(n)
    salvarDownload(n)
  end)
  drawBtn(nitro, ox, oy, appsX, 0, appsW, compact and "★/apps" or "★ /apps", T.white, T.accent, function(n)
    salvarApps(n)
  end)

  -- Aba editavel do arquivo
  local fileX = (brandW > 0) and (brandW + 1) or 1
  local fileW = math.max(8, runX - fileX - 1)
  local nomeAtivo = (app.modoDigitar == "nome")
  local tabBg = nomeAtivo and T.surface or T.bg
  local tabBar = nomeAtivo and T.warn or (temErro and T.err or (app.modificado and T.warn or T.ok))
  local dot = temErro and "✕" or (app.modificado and "●" or "◆")

  nitro.rect(ox + fileX, oy, fileW, 1, tabBg)
  nitro.put(ox + fileX, oy, "▌", tabBar, tabBg)
  nitro.put(ox + fileX + 1, oy, dot, tabBar, tabBg)

  local arqMax = math.max(4, fileW - 3)
  local arqRaw = app.arquivo .. (nomeAtivo and "█" or "")
  local arqView = (ulen(arqRaw) > arqMax) and utail(arqRaw, arqMax) or arqRaw
  nitro.put(ox + fileX + 3, oy, arqView, nomeAtivo and T.warn or T.text, tabBg)

  addHit(fileX, 0, fileW, 1, function()
    app.modoDigitar = "nome"
    pushOut("[SYS] Editando nome do arquivo (Enter confirma).")
  end)

  -- ================= SUB-BARRA DE STATUS (ry = 1) =================
  nitro.rect(ox, oy + 1, w, 1, T.panel)

  local modoTxt = " ● CODIGO "
  local modoBg = T.accent
  local modoFg = T.white
  if app.modoDigitar == "editar" then
    modoTxt = " ✎ EDITAR "
    modoBg = T.warn
    modoFg = T.darkText
  elseif app.modoDigitar == "prompt" then
    modoTxt = " ✦ PROMPT "
    modoBg = T.ok
    modoFg = T.darkText
  elseif app.modoDigitar == "nome" then
    modoTxt = " ✎ ARQUIVO "
    modoBg = T.accent2
    modoFg = T.white
  elseif temErro then
    modoTxt = " ✕ ERRO "
    modoBg = T.err
    modoFg = T.white
  end

  local modoW = ulen(modoTxt)
  nitro.rect(ox + 1, oy + 1, modoW, 1, modoBg)
  nitro.put(ox + 1, oy + 1, modoTxt, modoFg, modoBg)

  local delW = 5
  local addW = 5
  local delX = w - delW - 1
  local addX = delX - addW - 1
  local rightLimit = addX

  -- Botao rapido "Fix Erro" aparece quando o Run detecta falha
  if temErro then
    local fixW = (w >= 56) and 12 or 7
    local fixLabel = (fixW >= 12) and "✦ Fix Erro" or "✦ Fix"
    local fixX = addX - fixW - 1
    local fixBg = app.iaOcupado and T.surface or T.warn
    local fixFg = app.iaOcupado and T.dim or T.darkText
    drawBtn(nitro, ox, oy, fixX, 1, fixW, fixLabel, fixFg, fixBg, function(n)
      corrigirErroComIA(n)
    end)
    rightLimit = fixX
  end

  drawBtn(nitro, ox, oy, addX, 1, addW, "+Ln", T.ok, T.surface, function()
    inserirNovaLinha()
  end)
  drawBtn(nitro, ox, oy, delX, 1, delW, "-Ln", T.err, T.surface, function()
    removerLinhaAtual()
  end)

  local infoX = 2 + modoW
  local infoMax = math.max(0, rightLimit - infoX - 1)
  if infoMax > 0 then
    if temErro and app.modoDigitar ~= "prompt" and app.modoDigitar ~= "nome" then
      local errBar = app.erroLinha
        and string.format(" ✕ Ln %d: %s", app.erroLinha, app.erroMsg)
        or (" ✕ " .. tostring(app.erroMsg))
      nitro.put(ox + infoX, oy + 1, usub(errBar, infoMax), T.err, T.panel)
    else
      local bytes = #table.concat(app.linhas, "\n")
      local pct = math.floor((app.cursorY / math.max(1, #app.linhas)) * 100)
      local infoStr = string.format(" Ln %d/%d (%d%%) │ %d B │ %s │ %dx%d │ [R] Run",
        app.cursorY, #app.linhas, pct, bytes, T.nome, w, h)
      nitro.put(ox + infoX, oy + 1, usub(infoStr, infoMax), T.dim, T.panel)
    end
  end

  -- ================= EDITOR DE CODIGO (Esquerda) =================
  local gutterW = 6
  local textW = math.max(10, codeW - gutterW - 1)

  nitro.rect(ox, oy + bodyY, gutterW, bodyH, T.gutter)
  nitro.rect(ox + gutterW, oy + bodyY, codeW - gutterW - 1, bodyH, T.bg)

  for i = 1, bodyH do
    local idx = app.scrollY + i
    local rowY = oy + bodyY + i - 1
    local l = app.linhas[idx]

    if not l then
      nitro.put(ox + 2, rowY, "~", T.border, T.gutter)
      nitro.put(ox + gutterW - 1, rowY, "│", T.border, T.gutter)
    else
      local sel = (idx == app.cursorY)
      local editando = (sel and app.modoDigitar == "editar")
      local isErr = (idx == app.erroLinha)

      local rowBg = sel and T.lineSel or T.bg
      local gutBg = sel and T.lineSel or T.gutter
      local numCor = editando and T.warn or (sel and T.accent or T.dim)
      local barCor = editando and T.warn or T.accent

      if isErr then
        rowBg = sel and T.errRowSel or T.errRow
        gutBg = sel and T.errRowSel or T.errBg
        numCor = sel and T.white or T.err
        barCor = T.err
      end

      if gutBg ~= T.gutter then nitro.rect(ox, rowY, gutterW, 1, gutBg) end
      if rowBg ~= T.bg then nitro.rect(ox + gutterW, rowY, codeW - gutterW - 1, 1, rowBg) end

      if sel or isErr then
        nitro.put(ox, rowY, "┃", barCor, gutBg)
      else
        nitro.put(ox, rowY, " ", T.gutter, gutBg)
      end
      nitro.put(ox + 1, rowY, string.format("%3d ", idx), numCor, gutBg)
      nitro.put(ox + gutterW - 1, rowY, isErr and "✕" or "│", (sel or isErr) and barCor or T.border, gutBg)

      local linhaRender = l
      if editando and ulen(l) >= textW then
        linhaRender = utail(l, math.max(1, textW - 1))
      end
      desenharLinhaLua(nitro, ox + gutterW + 1, rowY, textW - 1, linhaRender, rowBg, T, editando)
    end
  end

  addHit(0, bodyY, codeW - 1, bodyH, function(_, _, ry)
    local alvo = app.scrollY + (ry - bodyY) + 1
    if app.linhas[alvo] then
      if app.cursorY == alvo and app.modoDigitar == "codigo" then
        app.modoDigitar = "editar"
      else
        app.cursorY = alvo
        app.modoDigitar = "codigo"
      end
    end
  end)

  -- Scrollbar vertical com indicador de erro
  local sbRx = codeW - 1
  local totalL = math.max(1, #app.linhas)
  local thumbH = math.max(1, math.min(bodyH, math.floor((bodyH / totalL) * bodyH)))
  local maxScroll = math.max(1, totalL - bodyH)
  local thumbOff = math.floor((math.min(app.scrollY, maxScroll) / maxScroll) * (bodyH - thumbH))
  local errSbRow = nil
  if app.erroLinha and app.erroLinha >= 1 and app.erroLinha <= totalL then
    errSbRow = math.min(bodyH - 1, math.floor(((app.erroLinha - 1) / totalL) * bodyH))
  end

  for i = 0, bodyH - 1 do
    local isThumb = (i >= thumbOff and i < thumbOff + thumbH)
    if errSbRow == i then
      nitro.put(ox + sbRx, oy + bodyY + i, "━", T.err, T.bg)
    else
      nitro.put(ox + sbRx, oy + bodyY + i, isThumb and "┃" or "│", isThumb and T.accent or T.border, T.bg)
    end
  end
  addHit(sbRx, bodyY, 1, bodyH, function(_, _, ry)
    local mid = bodyY + math.floor(bodyH / 2)
    if ry < mid then
      app.scrollY = math.max(0, app.scrollY - 4)
    else
      app.scrollY = math.min(math.max(0, #app.linhas - bodyH), app.scrollY + 4)
    end
  end)

  -- Divisoria vertical fina entre Editor e Painel IA
  for i = 0, bodyH - 1 do
    nitro.put(ox + sepX, oy + bodyY + i, "│", T.border, T.panel)
  end

  -- ================= PAINEL LATERAL DE IA (Direita) =================
  nitro.rect(ox + aiX, oy + bodyY, aiW, bodyH, T.panel)

  -- Cabecalho do painel IA
  nitro.rect(ox + aiX, oy + bodyY, aiW, 1, T.bar)
  nitro.put(ox + aiX + 1, oy + bodyY, "✦ NITRO IA", T.accent2, T.bar)
  local stTxt = app.iaOcupado and "◈ BUSY" or "● LIVRE"
  local stCor = app.iaOcupado and T.warn or T.ok
  local stW = ulen(stTxt)
  nitro.put(ox + aiX + aiW - stW - 1, oy + bodyY, stTxt, stCor, T.bar)

  local innerX = aiX + 1
  local innerW = aiW - 2

  -- Abas segmentadas (Gerar | Fix | Expl)
  nitro.rect(ox + innerX, oy + bodyY + 1, innerW, 1, T.bgDeep)
  local tabW = math.floor((innerW - 2) / 3)
  local modos = {
    { id = "gerar",    label = "Gerar", cor = T.accent,  fg = T.white },
    { id = "corrigir", label = "Fix",   cor = T.warn,    fg = T.darkText },
    { id = "explicar", label = "Expl",  cor = T.accent2, fg = T.white },
  }
  for i = 1, 3 do
    local m = modos[i]
    local tx = innerX + (i - 1) * (tabW + 1)
    local tw = (i == 3) and (innerW - (tx - innerX)) or tabW
    local ativo = (app.iaModo == m.id)
    local tBg = ativo and m.cor or T.bgDeep
    local tFg = ativo and m.fg or T.dim
    drawBtn(nitro, ox, oy, tx, bodyY + 1, tw, m.label, tFg, tBg, function()
      app.iaModo = m.id
      pushOut("[SYS] Modo IA: " .. m.id)
    end)
  end

  -- Layout vertical adaptativo (aproveita janela grande com caixa de prompt mais alta)
  local pAtivo = (app.modoDigitar == "prompt")
  local hasFrame = (bodyH >= 10)
  local promptH = (bodyH >= 22) and 7 or ((bodyH >= 17) and 5 or ((bodyH >= 14) and 4 or ((bodyH >= 11) and 3 or 2)))
  local frameCor = pAtivo and T.ok or T.border
  local pBoxBg = pAtivo and T.bg or T.bgDeep

  local promptTopY = bodyY + 2
  local promptTextY = bodyY + 3

  if hasFrame then
    local tituloP = pAtivo and " Prompt ✎ " or " Prompt "
    local cntStr = string.format(" %d/%d ", #app.prompt, MAX_PROMPT)
    local fill = math.max(0, innerW - 2 - ulen(tituloP) - ulen(cntStr))
    nitro.put(ox + innerX, oy + promptTopY, "╭", frameCor, T.panel)
    nitro.put(ox + innerX + 1, oy + promptTopY, tituloP, pAtivo and T.ok or T.text, T.panel)
    local midX = innerX + 1 + ulen(tituloP)
    if fill > 0 then
      nitro.put(ox + midX, oy + promptTopY, string.rep("─", fill), frameCor, T.panel)
    end
    local cntX = midX + fill
    if cntX + ulen(cntStr) < innerX + innerW then
      nitro.put(ox + cntX, oy + promptTopY, cntStr, T.dim, T.panel)
    end
    nitro.put(ox + innerX + innerW - 1, oy + promptTopY, "╮", frameCor, T.panel)
  else
    nitro.put(ox + innerX, oy + promptTopY, pAtivo and "Prompt [ativo]" or "Prompt:", pAtivo and T.ok or T.dim, T.panel)
  end

  local pInnerW = hasFrame and math.max(6, innerW - 2) or innerW
  nitro.rect(ox + innerX, oy + promptTextY, innerW, promptH, pBoxBg)
  local pTexto = app.prompt .. (pAtivo and "█" or "")
  local pLinhas = wrapTexto(pTexto, pInnerW - 1, promptH)

  for i = 1, promptH do
    local rowY = oy + promptTextY + i - 1
    if hasFrame then
      nitro.put(ox + innerX, rowY, "│", frameCor, pBoxBg)
      nitro.put(ox + innerX + innerW - 1, rowY, "│", frameCor, pBoxBg)
    end
    local txt = pLinhas[i]
    if txt and txt ~= "" then
      nitro.put(ox + innerX + (hasFrame and 1 or 0), rowY, usub(txt, pInnerW), pAtivo and T.white or T.text, pBoxBg)
    elseif i == 1 and app.prompt == "" and not pAtivo then
      nitro.put(ox + innerX + (hasFrame and 1 or 0), rowY, usub("Toque p/ digitar...", pInnerW), T.dim, pBoxBg)
    end
  end

  if hasFrame then
    local botY = promptTextY + promptH
    nitro.put(ox + innerX, oy + botY, "╰" .. string.rep("─", math.max(0, innerW - 2)) .. "╯", frameCor, T.panel)
  end

  addHit(innerX, promptTopY, innerW, promptH + (hasFrame and 2 or 1), function()
    app.modoDigitar = "prompt"
    pushOut("[SYS] Digite o prompt e pressione Enter.")
  end)

  local afterPromptY = hasFrame and (promptTextY + promptH + 1) or (promptTextY + promptH)
  local spacious = (bodyH >= 15)
  local sendY = afterPromptY + (spacious and 1 or 0)
  local applyY = sendY + (spacious and 2 or 1)

  if sendY < bodyY + bodyH then
    local sendBg = app.iaOcupado and T.warn or T.accent
    local sendFg = app.iaOcupado and T.darkText or T.white
    local sendTxt = app.iaOcupado and "◈ Processando..." or "▶ Enviar para IA"
    drawBtn(nitro, ox, oy, innerX, sendY, innerW, sendTxt, sendFg, sendBg, function(n)
      app.modoDigitar = "codigo"
      chamarIA(n, false)
    end)
  end

  if applyY < bodyY + bodyH then
    local temResp = (app.ultimaRespostaIA ~= "")
    local appBg = temResp and T.ok or T.surface
    local appFg = temResp and T.darkText or T.dim
    drawBtn(nitro, ox, oy, innerX, applyY, innerW, "✓ Aplicar Codigo", appFg, appBg, function()
      aplicarRespostaIA()
    end)
  end

  -- Divisoria e legenda de atalhos
  local divY = applyY + 1
  local tipY = divY + 1
  if divY < bodyY + bodyH - 1 then
    nitro.put(ox + innerX, oy + divY, string.rep("─", innerW), T.border, T.panel)
  end

  local atalhos = {
    { "R", "Run",   "F", "FixErr" },
    { "G", "Gerar", "K", "Fix"    },
    { "A", "Aplic", "T", "Tema"   },
    { "L", "Load",  "Z", "Janela" },
  }
  local halfW = math.floor(innerW / 2)
  for i = 1, #atalhos do
    local ty = tipY + i - 1
    if ty < bodyY + bodyH then
      local a = atalhos[i]
      local c1 = (a[1] == "R") and T.ok or T.accent
      local c2 = (a[3] == "F" or a[3] == "Z") and T.warn or T.accent2
      nitro.put(ox + innerX, oy + ty, a[1], c1, T.surface)
      nitro.put(ox + innerX + 2, oy + ty, usub(a[2], math.max(1, halfW - 2)), T.dim, T.panel)
      if halfW >= 8 then
        nitro.put(ox + innerX + halfW, oy + ty, a[3], c2, T.surface)
        nitro.put(ox + innerX + halfW + 2, oy + ty, usub(a[4], math.max(1, innerW - halfW - 2)), T.dim, T.panel)
      end
    end
  end

  -- ================= TERMINAL OUTPUT (Inferior) =================
  nitro.rect(ox, oy + outY, w, outH, T.bgDeep)
  nitro.rect(ox, oy + outY, w, 1, T.bar)
  nitro.put(ox, oy + outY, string.rep("─", w), T.border, T.bar)

  nitro.rect(ox + 1, oy + outY, 10, 1, T.surface)
  nitro.put(ox + 1, oy + outY, " ▸ OUTPUT ", T.ok, T.surface)

  local clrW = 8
  local navW = 3
  local clrX = w - clrW - 1
  local dnX = clrX - navW - 1
  local upX = dnX - navW - 1

  local metaX = 12
  local metaMax = math.max(0, upX - metaX - 1)
  local metaOut = string.format(" %dms │ %d logs ", app.ultimoMs, #app.output)
  if metaMax > 4 then
    nitro.put(ox + metaX, oy + outY, usub(metaOut, metaMax), T.dim, T.bar)
  end

  local visOut = outH - 1
  drawBtn(nitro, ox, oy, upX, outY, navW, "▲", T.text, T.surface, function()
    app.scrollOut = math.max(0, app.scrollOut - 1)
  end)
  drawBtn(nitro, ox, oy, dnX, outY, navW, "▼", T.text, T.surface, function()
    app.scrollOut = math.min(math.max(0, #app.output - visOut), app.scrollOut + 1)
  end)
  drawBtn(nitro, ox, oy, clrX, outY, clrW, "✕ Limpar", T.dim, T.surface, function()
    app.output = { "[SYS] Output limpo." }
    app.scrollOut = 0
  end)

  for i = 1, visOut do
    local idx = app.scrollOut + i
    local linha = app.output[idx]
    if not linha then break end
    desenharLinhaOutput(nitro, ox + 1, oy + outY + i, w - 2, linha, T)
  end

  addHit(0, outY + 1, w, visOut, function(_, _, ry, btn)
    local mid = outY + 1 + math.floor(visOut / 2)
    if btn == 1 or ry < mid then
      app.scrollOut = math.max(0, app.scrollOut - 1)
    else
      app.scrollOut = math.min(math.max(0, #app.output - visOut), app.scrollOut + 1)
    end
  end)
end

-- ================= EVENTOS DE TECLADO E TOQUE =================

local function parseKeyArgs(self, a, b, c)
  if isNitro(self) then
    return self, num(a, 0), num(b, 0)
  elseif type(self) == "number" then
    return app._nitro, num(self, 0), num(a, 0)
  elseif isNitro(a) then
    return a, num(b, 0), num(c, 0)
  elseif isNitro(c) then
    return c, num(a, 0), num(b, 0)
  end
  return app._nitro, num(a, 0), num(b, 0)
end

function app:onKey(a, b, c)
  local nitro, ch, code = parseKeyArgs(self, a, b, c)

  if ch == 27 or code == 1 then
    app.modoDigitar = "codigo"
    return true
  end

  if app.modoDigitar == "nome" then
    if ch == 13 then
      app.arquivo = limparNome(app.arquivo)
      app.modoDigitar = "codigo"
    elseif ch == 8 then
      app.arquivo = string.sub(app.arquivo, 1, -2)
    elseif ch >= 32 and ch <= 126 and #app.arquivo < 40 then
      app.arquivo = app.arquivo .. string.char(ch)
    end
    return true
  end

  if app.modoDigitar == "prompt" then
    if ch == 13 then
      app.modoDigitar = "codigo"
      chamarIA(nitro, false)
    elseif ch == 8 then
      app.prompt = string.sub(app.prompt, 1, -2)
    elseif ch >= 32 and ch <= 126 and #app.prompt < MAX_PROMPT then
      app.prompt = app.prompt .. string.char(ch)
    end
    return true
  end

  if app.modoDigitar == "editar" then
    local cur = app.linhas[app.cursorY] or ""
    if ch == 13 then
      app.modoDigitar = "codigo"
    elseif ch == 8 then
      app.linhas[app.cursorY] = string.sub(cur, 1, -2)
      app.modificado = true
    elseif ch >= 32 and ch <= 126 then
      app.linhas[app.cursorY] = cur .. string.char(ch)
      app.modificado = true
    end
    return true
  end

  if ch == 13 then
    app.modoDigitar = "editar"
  elseif ch == 43 then
    inserirNovaLinha()
  elseif (code == 211 or ch == 127) then
    removerLinhaAtual()
  elseif ch == 114 or ch == 82 then
    executarCodigo(nitro)
  elseif ch == 102 or ch == 70 then
    corrigirErroComIA(nitro)
  elseif ch == 103 or ch == 71 then
    app.iaModo = "gerar"
    chamarIA(nitro, false)
  elseif ch == 107 or ch == 75 then
    app.iaModo = "corrigir"
    chamarIA(nitro, false)
  elseif ch == 101 or ch == 69 then
    app.iaModo = "explicar"
    chamarIA(nitro, false)
  elseif ch == 97 or ch == 65 then
    aplicarRespostaIA()
  elseif ch == 108 or ch == 76 then
    carregarDownload(nitro)
  elseif ch == 116 or ch == 84 then
    trocarTema()
  elseif ch == 122 or ch == 90 then
    alternarTamanho(self)
  elseif code == 200 and app.cursorY > 1 then
    app.cursorY = app.cursorY - 1
    if app.cursorY <= app.scrollY then
      app.scrollY = math.max(0, app.cursorY - 1)
    end
  elseif code == 208 and app.cursorY < #app.linhas then
    app.cursorY = app.cursorY + 1
    if app.cursorY > app.scrollY + app._bodyH then
      app.scrollY = app.cursorY - app._bodyH
    end
  end
  return true
end

local function parseTouchArgs(self, a, b, c, d)
  local nitro, x, y, btn
  if isNitro(self) then
    nitro = self
    if isEvent(a) then
      x, y, btn = a.x, a.y, a.btn or a.button or b
    else
      x, y, btn = a, b, c
    end
  elseif type(self) == "number" then
    nitro = app._nitro
    x, y, btn = self, a, b
  elseif isNitro(a) then
    nitro = a
    if isEvent(b) then
      x, y, btn = b.x, b.y, b.btn or b.button or c
    else
      x, y, btn = b, c, d
    end
  elseif isEvent(a) then
    nitro = isNitro(b) and b or app._nitro
    x, y, btn = a.x, a.y, a.btn or a.button or c
  else
    nitro = isNitro(d) and d or app._nitro
    x, y, btn = a, b, c
  end
  return nitro or app._nitro, num(x, nil), num(y, nil), num(btn, 0)
end

local function toRelCoords(self, x, y)
  local ox = (type(self) == "table" and not isNitro(self) and num(self.x, nil)) or app._ox
  local oy = (type(self) == "table" and not isNitro(self) and num(self.y, nil)) or app._oy
  local w = (type(self) == "table" and not isNitro(self) and num(self.w, nil)) or app._w
  local h = (type(self) == "table" and not isNitro(self) and num(self.h, nil)) or app._h

  if x == 0 or y == 0 then
    app._coordMode = "rel0"
  elseif x < ox or y < oy then
    if app._coordMode ~= "rel0" then
      app._coordMode = "rel1"
    end
  elseif x >= w or y >= h then
    app._coordMode = "abs"
  end

  if app._coordMode == "rel0" then
    return x, y
  elseif app._coordMode == "rel1" then
    return x - 1, y - 1
  end
  return x - ox, y - oy
end

function app:onTouch(a, b, c, d)
  local nitro, x, y, btn = parseTouchArgs(self, a, b, c, d)
  if not x or not y then return false end

  local rx, ry = toRelCoords(self, x, y)
  app._lastTouch = string.format("raw(%d,%d) -> rel(%d,%d) mode=%s", x, y, rx, ry, tostring(app._coordMode or "abs"))

  for i = #app._hits, 1, -1 do
    local hit = app._hits[i]
    if rx >= hit.x1 and rx <= hit.x2 and ry >= hit.y1 and ry <= hit.y2 then
      if type(hit.fn) == "function" then
        hit.fn(nitro, rx, ry, btn)
      end
      return true
    end
  end
  return false
end

-- ================= COMANDOS =================

app.commands = {
  open = function(nome)
    app.arquivo = limparNome(nome)
    return "Arquivo alvo: " .. app.arquivo
  end,
  run = function()
    local ok = executarCodigo(app._nitro)
    return ok and "Validacao/Run OK" or ("Erro" .. (app.erroLinha and (" na linha " .. app.erroLinha) or ""))
  end,
  fixerro = function()
    if not app.erroMsg then return "Nenhum erro ativo" end
    corrigirErroComIA(app._nitro)
    return "Fix Erro enviado para IA"
  end,
  tema = function()
    trocarTema()
    return "Tema ativo: " .. TEMAS[app.temaIdx].nome
  end,
  size = function()
    alternarTamanho(app)
    local sz = TAMANHOS[app.sizeIdx]
    return string.format("Janela: %s (%dx%d)", sz.nome, sz.w, sz.h)
  end,
  out = function()
    return app.output[#app.output] or "Sem output"
  end,
  clear = function()
    app.output = { "[SYS] Output limpo." }
    app.scrollOut = 0
    return "Output limpo"
  end,
  debug = function()
    return "Touch: " .. app._lastTouch .. string.format(" | win(%d,%d %dx%d) hits=%d", app._ox, app._oy, app._w, app._h, #app._hits)
  end,
}

return app
