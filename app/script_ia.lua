-- name: Editor Lua + IA
-- desc: IDE Lua com IA local, validador estatico, save /Download e /apps e config persistente

local CFG_ID = "editor_lua_ia"
local MAX_PROMPT = 1000
local MAX_OUTPUT = 200
local MAX_FILE = 65536
local NOTIFY_GAP = 11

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
}

local TAMANHOS = {
  { nome = "Grande",   w = 116, h = 34 },
  { nome = "Media",    w = 96,  h = 28 },
  { nome = "Compacta", w = 76,  h = 24 },
}

-- ================= UTILITARIOS UTF-8 =================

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
  txt = string.gsub(txt, "^```[%w]*%s*\r?\n", "")
  txt = string.gsub(txt, "\r?\n```%s*$", "")
  return txt
end

local function limparNome(nome)
  nome = tostring(nome or "script_ia.lua")
  nome = string.gsub(nome, "^/+", "")
  nome = string.gsub(nome, ".*/", "")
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

-- ================= PALETA DE TEMAS (SALVA EM nitro.cfg) =================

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
    "-- name: Novo App",
    "-- desc: App feito no Editor Lua + IA",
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
    "[SYS] Editor Lua + IA pronto (Nitro API 1.67).",
    "[TIP] [R]Run [S]/Download [P]/apps [L]Load [T]Tema [Z]Tela",
  },
  scrollOut = 0,
  ultimaRespostaIA = "",
  ultimoNotify = 0,
  _cfgCarregada = false,
  _nitro = nil,
  _ox = 0,
  _oy = 0,
  _w = 116,
  _h = 34,
  _bodyH = 24,
  _hits = {},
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
  if t > 0 and (t - app.ultimoNotify) < NOTIFY_GAP then return end
  app.ultimoNotify = t
  pcall(nitro.notify, usub(tostring(msg), 40), tipo or "ok")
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

-- ================= PERSISTENCIA (nitro.cfg.save / load) =================

local function salvarCfg(nitro, silencioso)
  nitro = nitro or app._nitro
  if not nitro or type(nitro.cfg) ~= "table" or type(nitro.cfg.save) ~= "function" then
    if not silencioso then
      pushOut("[WARN] nitro.cfg.save indisponivel neste ambiente.")
    end
    return false
  end
  local dados = {
    temaIdx = app.temaIdx,
    sizeIdx = app.sizeIdx,
    arquivo = app.arquivo,
    iaModo  = app.iaModo,
    prompt  = string.sub(app.prompt or "", 1, 500),
  }
  local okCall, res, err = pcall(nitro.cfg.save, CFG_ID, dados)
  if not okCall then
    if not silencioso then pushOut("[ERR] cfg.save: " .. tostring(res)) end
    return false
  end
  if res == false or (res == nil and err ~= nil) then
    if not silencioso then pushOut("[ERR] cfg.save: " .. tostring(err or "recusado")) end
    return false
  end
  if not silencioso then
    pushOut("[CFG] Salvo em /cfg/" .. CFG_ID .. "/ (" .. TEMAS[app.temaIdx].nome .. ").")
  end
  return true
end

local function carregarCfg(nitro, selfRef)
  if app._cfgCarregada then return end
  app._cfgCarregada = true
  nitro = nitro or app._nitro
  if not nitro or type(nitro.cfg) ~= "table" or type(nitro.cfg.load) ~= "function" then
    return
  end
  local okCall, dados = pcall(nitro.cfg.load, CFG_ID)
  if not okCall or type(dados) ~= "table" then
    return
  end
  if type(dados.temaIdx) == "number" and TEMAS[dados.temaIdx] then
    app.temaIdx = dados.temaIdx
  end
  if type(dados.sizeIdx) == "number" and TAMANHOS[dados.sizeIdx] then
    app.sizeIdx = dados.sizeIdx
    local sz = TAMANHOS[app.sizeIdx]
    app.w = sz.w
    app.h = sz.h
    if type(selfRef) == "table" and not isNitro(selfRef) then
      selfRef.w = sz.w
      selfRef.h = sz.h
    end
  end
  if type(dados.arquivo) == "string" and dados.arquivo ~= "" then
    app.arquivo = limparNome(dados.arquivo)
  end
  if dados.iaModo == "gerar" or dados.iaModo == "corrigir" or dados.iaModo == "explicar" then
    app.iaModo = dados.iaModo
  end
  if type(dados.prompt) == "string" and dados.prompt ~= "" then
    app.prompt = string.sub(dados.prompt, 1, MAX_PROMPT)
  end
  pushOut(string.format("[CFG] Restaurado: tema %s, janela %s, arq %s",
    TEMAS[app.temaIdx].nome, TAMANHOS[app.sizeIdx].nome, app.arquivo))
end

local function trocarTema(nitro)
  app.temaIdx = (app.temaIdx % #TEMAS) + 1
  local salvou = salvarCfg(nitro, true)
  pushOut("[SYS] Tema: " .. TEMAS[app.temaIdx].nome .. (salvou and " (salvo)" or " (nao salvo)"))
end

local function alternarTamanho(selfRef, nitro)
  app.sizeIdx = (app.sizeIdx % #TAMANHOS) + 1
  local sz = TAMANHOS[app.sizeIdx]
  app.w = sz.w
  app.h = sz.h
  if type(selfRef) == "table" and not isNitro(selfRef) then
    selfRef.w = sz.w
    selfRef.h = sz.h
  end
  local salvou = salvarCfg(nitro, true)
  pushOut(string.format("[SYS] Janela: %s (%dx%d)%s",
    sz.nome, sz.w, sz.h, salvou and " (salvo)" or ""))
end

-- ================= VALIDADOR ESTATICO LUA (SEM LOAD / SEM ANTIVIRUS) =================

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
        if fim then emBlocoCom = false; i = fim + 2 else break end
      elseif emLongStr then
        local fim = string.find(s, "]]", i, true)
        if fim then emLongStr = false; i = fim + 2 else break end
      else
        local rest = string.sub(s, i)
        if string.sub(rest, 1, 4) == "--[[" then
          emBlocoCom = true; i = i + 4
        elseif string.sub(rest, 1, 2) == "--" then
          break
        elseif string.sub(rest, 1, 2) == "[[" then
          emLongStr = true; i = i + 2
        else
          local ch = string.sub(s, i, i)
          if ch == "'" or ch == '"' then
            local j = i + 1
            local fechou = false
            while j <= n do
              local cj = string.sub(s, j, j)
              if cj == "\\" then j = j + 2
              elseif cj == ch then fechou = true; break
              else j = j + 1 end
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
            if tok == "body" and ehCampo then temBody = true end
            if not ehCampo then
              if tok == "return" then
                temReturn = true
              elseif tok == "function" or tok == "if" then
                pilhaBlk[#pilhaBlk + 1] = { tok = tok, ln = lnIdx }
              elseif tok == "for" or tok == "while" then
                pilhaBlk[#pilhaBlk + 1] = { tok = tok, ln = lnIdx }
                esperaDo = true
              elseif tok == "do" then
                if esperaDo then esperaDo = false
                else pilhaBlk[#pilhaBlk + 1] = { tok = "do", ln = lnIdx } end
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
                  return false, lnIdx, "Esperado 'until' p/ 'repeat' da linha " .. topo.ln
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

  if emLongStr then return false, #linhas, "String longa '[[' nao fechada" end
  if #pilhaDel > 0 then
    local d = pilhaDel[#pilhaDel]
    return false, d.ln, "Falta fechar '" .. pares[d.ch] .. "' da linha " .. d.ln
  end
  if #pilhaBlk > 0 then
    local b = pilhaBlk[#pilhaBlk]
    local fecha = (b.tok == "repeat") and "until" or "end"
    return false, b.ln, "Falta '" .. fecha .. "' p/ '" .. b.tok .. "' da linha " .. b.ln
  end
  return true, nil, nil, { temBody = temBody, temReturn = temReturn }
end

local function executarCodigo(nitro)
  nitro = nitro or app._nitro
  limparErro()
  local nomeArq = limparNome(app.arquivo)
  local t0 = agora(nitro)
  local okVal, lnErr, msgErr, info = validarCodigoLua(app.linhas)
  app.ultimoMs = math.max(0, math.floor((agora(nitro) - t0) * 1000))

  if not okVal then
    pularParaErro(lnErr, msgErr, "sintaxe")
    pushOut(string.format("[ERR] Ln %d: %s", lnErr or 1, tostring(msgErr)))
    pushOut("[TIP] Toque em 'Fix Erro' ou [F] para a IA corrigir.")
    avisar(nitro, "Erro Ln " .. tostring(lnErr or 1), "err")
    return false
  end

  local resumo = (info.temBody and info.temReturn)
    and "App Nitro valido"
    or "Sintaxe Lua valida"
  pushOut(string.format("[OK %dms] %s: %s (%d linhas).", app.ultimoMs, nomeArq, resumo, #app.linhas))
  avisar(nitro, resumo, "ok")
  return true
end

-- ================= ARQUIVOS (/Download e /apps com verificacao real) =================

local function arquivoExiste(nitro, caminho)
  if not nitro or type(nitro.readFile) ~= "function" then return false end
  local okCall, conteudo = pcall(nitro.readFile, caminho)
  return okCall and type(conteudo) == "string"
end

local function nomeLivreEmPasta(nitro, pasta, nomeBase)
  local caminho = pasta .. "/" .. nomeBase
  if not arquivoExiste(nitro, caminho) then
    return nomeBase, false
  end
  local raiz = string.gsub(nomeBase, "%.lua$", "")
  for i = 2, 99 do
    local cand = string.format("%s_%d.lua", raiz, i)
    if not arquivoExiste(nitro, pasta .. "/" .. cand) then
      return cand, true
    end
  end
  return nomeBase, true
end

local function salvarDownload(nitro)
  nitro = nitro or app._nitro
  local nome = limparNome(app.arquivo)
  app.arquivo = nome
  local caminho = "/Download/" .. nome
  local texto = table.concat(app.linhas, "\n")
  if #texto > MAX_FILE then
    pushOut("[ERR] Arquivo maior que 64 KB.")
    return false
  end
  if not nitro or type(nitro.writeFile) ~= "function" then
    pushOut("[ERR] nitro.writeFile indisponivel.")
    return false
  end

  local okCall, res, err = pcall(nitro.writeFile, caminho, texto)
  if not okCall then
    pushOut("[ERR] writeFile erro: " .. tostring(res))
    avisar(nitro, "Falha ao salvar /Download", "err")
    return false
  end
  if res == false or (res == nil and err ~= nil) then
    pushOut("[ERR] Nao gravou " .. caminho .. ": " .. tostring(err or "negado"))
    avisar(nitro, "Erro: " .. tostring(err or "negado"), "err")
    return false
  end

  -- Confirma se realmente ficou gravado no disco
  if type(nitro.readFile) == "function" then
    local okR, lido = pcall(nitro.readFile, caminho)
    if not okR or type(lido) ~= "string" then
      pushOut("[ERR] writeFile retornou sem gravar " .. caminho)
      return false
    end
  end

  app.modificado = false
  salvarCfg(nitro, true)
  pushOut(string.format("[SAVE] Gravado em %s (%d B)", caminho, #texto))
  avisar(nitro, "Salvo: /Download/" .. nome, "ok")
  return true
end

local function salvarApps(nitro)
  nitro = nitro or app._nitro
  local nome = limparNome(app.arquivo)
  app.arquivo = nome
  local texto = table.concat(app.linhas, "\n")
  if #texto > MAX_FILE then
    pushOut("[ERR] Arquivo maior que 64 KB.")
    return false
  end
  if not nitro or type(nitro.files) ~= "table" or type(nitro.files.create) ~= "function" then
    pushOut("[ERR] nitro.files.create indisponivel.")
    pushOut("[TIP] Use [S] p/ salvar em /Download e instale pelo Terminal.")
    return false
  end

  -- nitro.files.create nunca sobrescreve: evita colisao automatica em /apps
  local nomeAlvo, renomeado = nomeLivreEmPasta(nitro, "/apps", nome)
  local caminho = "/apps/" .. nomeAlvo
  if renomeado then
    pushOut("[WARN] /apps/" .. nome .. " ja existe (API nao sobrescreve). Usando " .. nomeAlvo)
  end

  local okCall, res, err = pcall(nitro.files.create, caminho, texto)
  if okCall and res ~= false and not (res == nil and err ~= nil) then
    app.arquivo = nomeAlvo
    app.modificado = false
    salvarCfg(nitro, true)
    pushOut(string.format("[SAVE] Criado %s (%d B)", caminho, #texto))
    avisar(nitro, "Criado: " .. caminho, "ok")
    return true
  end

  local motivo = okCall and tostring(err or "permissao negada ou caminho bloqueado") or tostring(res)
  pushOut("[ERR] files.create(" .. caminho .. "): " .. motivo)

  -- Se /apps/ for bloqueado pela API, tenta fallback em /Download para nao perder o codigo
  if type(nitro.writeFile) == "function" then
    local okDl, resDl = pcall(nitro.writeFile, "/Download/" .. nome, texto)
    if okDl and resDl ~= false then
      app.modificado = false
      pushOut("[WARN] Salvo em /Download/" .. nome .. " como backup.")
      pushOut("[TIP] No Terminal: cp /Download/" .. nome .. " /apps/" .. nome)
      avisar(nitro, "Backup em /Download/" .. nome, "warn")
      return false
    end
  end
  avisar(nitro, "Falha ao criar em /apps", "err")
  return false
end

local function carregarArquivo(nitro)
  nitro = nitro or app._nitro
  local nome = limparNome(app.arquivo)
  app.arquivo = nome
  if not nitro or type(nitro.readFile) ~= "function" then
    pushOut("[ERR] nitro.readFile indisponivel.")
    return false
  end

  local caminhos = { "/Download/" .. nome, "/apps/" .. nome }
  for i = 1, #caminhos do
    local okCall, txt = pcall(nitro.readFile, caminhos[i])
    if okCall and type(txt) == "string" then
      app.linhas = splitLinhas(txt)
      app.cursorY = 1
      app.scrollY = 0
      app.modificado = false
      limparErro()
      salvarCfg(nitro, true)
      pushOut(string.format("[LOAD] Carregado %s (%d B)", caminhos[i], #txt))
      avisar(nitro, "Aberto: " .. nome, "ok")
      return true
    end
  end

  pushOut("[ERR] Nao encontrado em /Download/ nem /apps/: " .. nome)
  return false
end

-- ================= ACOES DE IA (nitro.ia -> 127.0.0.1:8080/ia) =================

local function trechoCodigoParaPrompt(maxLen, linhaFoco)
  local completo = table.concat(app.linhas, "\n")
  if #completo <= maxLen then return completo end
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
      if acc + sz <= maxLen then ini = ini - 1; acc = acc + sz; mudou = true end
    end
    if fim < total then
      local sz = #(app.linhas[fim + 1] or "") + 1
      if acc + sz <= maxLen then fim = fim + 1; acc = acc + sz; mudou = true end
    end
    if not mudou then break end
  end
  local partes = {}
  for i = ini, fim do partes[#partes + 1] = app.linhas[i] or "" end
  return string.sub(table.concat(partes, "\n"), 1, maxLen)
end

local function montarPrompt(comContextoErro)
  local base = ""
  if app.iaModo == "corrigir" then
    if (comContextoErro == true or app.erroMsg ~= nil) and app.erroMsg then
      local msgCurta = string.sub(tostring(app.erroMsg), 1, 160)
      local cab = app.erroLinha
        and string.format("Corrige erro na linha %d (%s) neste Lua para Nitro OS:\n", app.erroLinha, msgCurta)
        or string.format("Corrige erro (%s) neste Lua para Nitro OS:\n", msgCurta)
      base = cab .. trechoCodigoParaPrompt(math.max(80, MAX_PROMPT - #cab), app.erroLinha)
    else
      local cab = "Corrige bugs neste Lua para API nitro do Nitro OS:\n"
      base = cab .. trechoCodigoParaPrompt(MAX_PROMPT - #cab, app.cursorY)
    end
  elseif app.iaModo == "explicar" then
    local cab = "Resume em 3 linhas o que este Lua faz:\n"
    base = cab .. trechoCodigoParaPrompt(MAX_PROMPT - #cab, app.cursorY)
  else
    base = "Gera um app Lua curto para Nitro OS (API nitro):\n" .. app.prompt
  end
  if #base > MAX_PROMPT then base = string.sub(base, 1, MAX_PROMPT) end
  return base
end

local function chamarIA(nitro, comContextoErro)
  nitro = nitro or app._nitro
  if app.iaOcupado then
    pushOut("[WARN] 1 pedido por vez: aguarde a IA.")
    return
  end
  if not nitro or type(nitro.ia) ~= "function" then
    pushOut("[ERR] nitro.ia indisponivel neste ambiente.")
    return
  end

  salvarCfg(nitro, true)
  app.iaOcupado = true
  local t0 = agora(nitro)
  local promptFinal = montarPrompt(comContextoErro)
  pushOut(string.format("[IA:%s] Enviando (%d chars)...", app.iaModo, #promptFinal))

  local okCall, resp, err = pcall(nitro.ia, promptFinal)
  app.iaOcupado = false
  app.ultimoMs = math.max(0, math.floor((agora(nitro) - t0) * 1000))

  if not okCall or resp == nil or resp == false then
    pushOut("[ERR] nitro.ia: " .. tostring(err or resp or "sem resposta"))
    avisar(nitro, "Erro na Nitro IA", "err")
    return
  end

  resp = tostring(resp)
  if #resp > 8192 then resp = string.sub(resp, 1, 8192) end
  app.ultimaRespostaIA = resp

  pushOut(string.format("[OK %dms] IA (%d bytes):", app.ultimoMs, #resp))
  pushOut(string.sub(resp, 1, 280))

  if app.iaModo == "gerar" and #resp > 0 then
    app.linhas = splitLinhas(extrairCodigoIA(resp))
    app.cursorY = 1
    app.scrollY = 0
    app.modificado = true
    limparErro()
    pushOut("[SYS] Codigo inserido no editor.")
  elseif app.iaModo == "corrigir" and #resp > 0 then
    pushOut("[TIP] Toque em 'Aplicar Codigo' ou [A] para aplicar.")
  end
  avisar(nitro, "IA OK (" .. app.ultimoMs .. "ms)", "ok")
end

local function corrigirErroComIA(nitro)
  if not app.erroMsg then
    pushOut("[WARN] Nenhum erro ativo para corrigir.")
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
  if app.erroLinha == app.cursorY then limparErro()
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
    x1 = rx, y1 = ry, x2 = rx + rw - 1, y2 = ry + rh - 1, fn = fn,
  }
end

local function drawBtn(nitro, ox, oy, rx, ry, w, label, fg, bg, fn)
  if w <= 0 then return end
  nitro.rect(ox + rx, oy + ry, w, 1, bg)
  nitro.put(ox + rx, oy + ry, padCenter(label, w), fg, bg)
  addHit(rx, ry, w, 1, fn)
end

local function desenharLinhaLua(nitro, x, y, maxW, linha, bg, T, comCursor)
  local i, len, col, prevPunct = 1, #linha, 0, ""
  while i <= len and col < maxW do
    local seg, cor
    local rest = string.sub(linha, i)
    if string.sub(rest, 1, 2) == "--" then
      seg = rest; cor = T.synComment; prevPunct = ""
    else
      local c1 = string.sub(rest, 1, 1)
      if c1 == '"' or c1 == "'" then
        local j = 2
        while j <= #rest do
          local cj = string.sub(rest, j, j)
          if cj == "\\" then j = j + 2
          elseif cj == c1 then break
          else j = j + 1 end
        end
        seg = string.sub(rest, 1, j); cor = T.synStr; prevPunct = ""
      elseif string.match(c1, "%s") then
        seg = string.match(rest, "^%s+"); cor = T.text
      elseif string.match(c1, "[%a_]") then
        seg = string.match(rest, "^[%a_][%w_]*")
        local after = string.sub(rest, #seg + 1)
        if KW[seg] then cor = T.synKw
        elseif CONST[seg] then cor = T.synConst
        elseif BUILTIN[seg] then cor = T.synApi
        elseif string.match(after, "^%s*[%(%{]") or prevPunct == ":" then cor = T.synFn
        else cor = T.text end
        prevPunct = ""
      elseif string.match(c1, "%d") then
        seg = string.match(rest, "^0[xX]%x+") or string.match(rest, "^%d+%.?%d*")
        cor = T.synNum; prevPunct = ""
      elseif string.find("()[]{}", c1, 1, true) then
        seg = c1; cor = T.synPunct; prevPunct = c1
      else
        local b = string.byte(rest, 1)
        local step = (b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1
        seg = string.sub(rest, 1, step); cor = T.synOp; prevPunct = seg
      end
    end
    if not seg or #seg == 0 then seg = string.sub(linha, i, i); cor = T.text end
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
    local tagCor, tagBg, txtCor = T.accent, T.surface, T.text
    if string.find(tag, "ERR", 1, true) then
      tagCor, tagBg, txtCor = T.white, T.err, T.err
    elseif string.find(tag, "WARN", 1, true) then
      tagCor, tagBg, txtCor = T.darkText, T.warn, T.warn
    elseif string.find(tag, "OK", 1, true) or string.find(tag, "SAVE", 1, true)
        or string.find(tag, "LOAD", 1, true) or string.find(tag, "CFG", 1, true) then
      tagCor, tagBg, txtCor = T.darkText, T.ok, T.text
    elseif string.find(tag, "IA:", 1, true) then
      tagCor, tagBg = T.white, T.accent
    elseif string.find(tag, "TIP", 1, true) then
      tagCor, tagBg, txtCor = T.dim, T.panel, T.dim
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
  app._nitro = nitro
  carregarCfg(nitro, self)

  local T = tema(nitro)
  local ox = num(self.x, 0)
  local oy = num(self.y, 0)
  local w = math.max(44, num(self.w, app.w))
  local h = math.max(16, num(self.h, app.h))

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

  nitro.rect(ox, oy, w, h, T.bg)

  -- ================= BARRA SUPERIOR (ry = 0) =================
  nitro.rect(ox, oy, w, 1, T.bar)

  local brandW = (w >= 64) and 9 or 0
  if brandW > 0 then
    nitro.rect(ox, oy, brandW, 1, T.surface)
    nitro.put(ox, oy, "▌", T.accent, T.surface)
    nitro.put(ox + 1, oy, "✦LUA+IA ", T.white, T.surface)
  end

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
  drawBtn(nitro, ox, oy, sizeX, 0, sizeW, (sizeW >= 7) and "⤢Tela" or "⤢", T.warn, T.surface, function(n)
    alternarTamanho(selfRef, n)
  end)
  drawBtn(nitro, ox, oy, temaX, 0, temaW, (temaW >= 7) and "◐Tema" or "◐", T.accent2, T.surface, function(n)
    trocarTema(n)
  end)
  drawBtn(nitro, ox, oy, loadX, 0, loadW, compact and "↓Ld" or "↓ Load", T.text, T.surface, function(n)
    carregarArquivo(n)
  end)
  drawBtn(nitro, ox, oy, dlX, 0, dlW, compact and "✓/DL" or "✓ /DL", T.ok, T.surface, function(n)
    salvarDownload(n)
  end)
  drawBtn(nitro, ox, oy, appsX, 0, appsW, compact and "★/apps" or "★ /apps", T.white, T.accent, function(n)
    salvarApps(n)
  end)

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
    pushOut("[SYS] Editando nome do arquivo (Enter confirma e salva cfg).")
  end)

  -- ================= SUB-BARRA DE STATUS (ry = 1) =================
  nitro.rect(ox, oy + 1, w, 1, T.panel)

  local modoTxt, modoBg, modoFg = " ● CODIGO ", T.accent, T.white
  if app.modoDigitar == "editar" then
    modoTxt, modoBg, modoFg = " ✎ EDITAR ", T.warn, T.darkText
  elseif app.modoDigitar == "prompt" then
    modoTxt, modoBg, modoFg = " ✦ PROMPT ", T.ok, T.darkText
  elseif app.modoDigitar == "nome" then
    modoTxt, modoBg, modoFg = " ✎ ARQUIVO ", T.accent2, T.white
  elseif temErro then
    modoTxt, modoBg, modoFg = " ✕ ERRO ", T.err, T.white
  end

  local modoW = ulen(modoTxt)
  nitro.rect(ox + 1, oy + 1, modoW, 1, modoBg)
  nitro.put(ox + 1, oy + 1, modoTxt, modoFg, modoBg)

  local delW, addW = 5, 5
  local delX = w - delW - 1
  local addX = delX - addW - 1
  local rightLimit = addX

  if temErro then
    local fixW = (w >= 56) and 12 or 7
    local fixX = addX - fixW - 1
    drawBtn(nitro, ox, oy, fixX, 1, fixW, (fixW >= 12) and "✦ Fix Erro" or "✦ Fix",
      app.iaOcupado and T.dim or T.darkText, app.iaOcupado and T.surface or T.warn, function(n)
        corrigirErroComIA(n)
      end)
    rightLimit = fixX
  end

  drawBtn(nitro, ox, oy, addX, 1, addW, "+Ln", T.ok, T.surface, function() inserirNovaLinha() end)
  drawBtn(nitro, ox, oy, delX, 1, delW, "-Ln", T.err, T.surface, function() removerLinhaAtual() end)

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
      local infoStr = string.format(" Ln %d/%d │ %d B │ %s │ [S]/DL [P]/apps",
        app.cursorY, #app.linhas, bytes, T.nome)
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

      nitro.put(ox, rowY, (sel or isErr) and "┃" or " ", (sel or isErr) and barCor or T.gutter, gutBg)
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

  -- Scrollbar vertical
  local sbRx = codeW - 1
  local totalL = math.max(1, #app.linhas)
  local thumbH = math.max(1, math.min(bodyH, math.floor((bodyH / totalL) * bodyH)))
  local maxScroll = math.max(1, totalL - bodyH)
  local thumbOff = math.floor((math.min(app.scrollY, maxScroll) / maxScroll) * (bodyH - thumbH))
  local errSbRow = (app.erroLinha and app.erroLinha >= 1 and app.erroLinha <= totalL)
    and math.min(bodyH - 1, math.floor(((app.erroLinha - 1) / totalL) * bodyH)) or nil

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
    if ry < mid then app.scrollY = math.max(0, app.scrollY - 4)
    else app.scrollY = math.min(math.max(0, #app.linhas - bodyH), app.scrollY + 4) end
  end)

  for i = 0, bodyH - 1 do
    nitro.put(ox + sepX, oy + bodyY + i, "│", T.border, T.panel)
  end

  -- ================= PAINEL LATERAL DE IA (Direita) =================
  nitro.rect(ox + aiX, oy + bodyY, aiW, bodyH, T.panel)
  nitro.rect(ox + aiX, oy + bodyY, aiW, 1, T.bar)
  nitro.put(ox + aiX + 1, oy + bodyY, "✦ NITRO IA", T.accent2, T.bar)

  local stTxt = app.iaOcupado and "◈ BUSY" or "● LIVRE"
  nitro.put(ox + aiX + aiW - ulen(stTxt) - 1, oy + bodyY, stTxt, app.iaOcupado and T.warn or T.ok, T.bar)

  local innerX, innerW = aiX + 1, aiW - 2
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
    drawBtn(nitro, ox, oy, tx, bodyY + 1, tw, m.label, ativo and m.fg or T.dim, ativo and m.cor or T.bgDeep, function(n)
      app.iaModo = m.id
      salvarCfg(n, true)
      pushOut("[SYS] Modo IA: " .. m.id)
    end)
  end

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
    if fill > 0 then nitro.put(ox + midX, oy + promptTopY, string.rep("─", fill), frameCor, T.panel) end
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
  local pLinhas = wrapTexto(app.prompt .. (pAtivo and "█" or ""), pInnerW - 1, promptH)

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
    nitro.put(ox + innerX, oy + promptTextY + promptH,
      "╰" .. string.rep("─", math.max(0, innerW - 2)) .. "╯", frameCor, T.panel)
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
    drawBtn(nitro, ox, oy, innerX, sendY, innerW,
      app.iaOcupado and "◈ Processando..." or "▶ Enviar para IA",
      app.iaOcupado and T.darkText or T.white,
      app.iaOcupado and T.warn or T.accent, function(n)
        app.modoDigitar = "codigo"
        chamarIA(n, false)
      end)
  end

  if applyY < bodyY + bodyH then
    local temResp = (app.ultimaRespostaIA ~= "")
    drawBtn(nitro, ox, oy, innerX, applyY, innerW, "✓ Aplicar Codigo",
      temResp and T.darkText or T.dim, temResp and T.ok or T.surface, function()
        aplicarRespostaIA()
      end)
  end

  local divY = applyY + 1
  local tipY = divY + 1
  if divY < bodyY + bodyH - 1 then
    nitro.put(ox + innerX, oy + divY, string.rep("─", innerW), T.border, T.panel)
  end

  local atalhos = {
    { "R", "Run",   "F", "FixErr" },
    { "S", "/DL",   "P", "/apps"  },
    { "L", "Load",  "A", "Aplic"  },
    { "T", "Tema",  "Z", "Janela" },
  }
  local halfW = math.floor(innerW / 2)
  for i = 1, #atalhos do
    local ty = tipY + i - 1
    if ty < bodyY + bodyH then
      local a = atalhos[i]
      nitro.put(ox + innerX, oy + ty, a[1], T.ok, T.surface)
      nitro.put(ox + innerX + 2, oy + ty, usub(a[2], math.max(1, halfW - 2)), T.dim, T.panel)
      if halfW >= 8 then
        nitro.put(ox + innerX + halfW, oy + ty, a[3], T.warn, T.surface)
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

  local clrW, navW = 8, 3
  local clrX = w - clrW - 1
  local dnX = clrX - navW - 1
  local upX = dnX - navW - 1

  local metaX = 12
  local metaMax = math.max(0, upX - metaX - 1)
  if metaMax > 4 then
    nitro.put(ox + metaX, oy + outY, usub(string.format(" %dms │ %d logs ", app.ultimoMs, #app.output), metaMax), T.dim, T.bar)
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
    local linha = app.output[app.scrollOut + i]
    if not linha then break end
    desenharLinhaOutput(nitro, ox + 1, oy + outY + i, w - 2, linha, T)
  end

  addHit(0, outY + 1, w, visOut, function(_, _, ry, btn)
    local mid = outY + 1 + math.floor(visOut / 2)
    if btn == 1 or ry < mid then app.scrollOut = math.max(0, app.scrollOut - 1)
    else app.scrollOut = math.min(math.max(0, #app.output - visOut), app.scrollOut + 1) end
  end)
end

-- ================= EVENTOS DE TECLADO E TOQUE =================

local function parseKeyArgs(self, a, b, c)
  if isNitro(self) then return self, num(a, 0), num(b, 0)
  elseif type(self) == "number" then return app._nitro, num(self, 0), num(a, 0)
  elseif isNitro(a) then return a, num(b, 0), num(c, 0)
  elseif isNitro(c) then return c, num(a, 0), num(b, 0) end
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
      salvarCfg(nitro, true)
      pushOut("[SYS] Arquivo alvo: " .. app.arquivo)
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

  if ch == 13 then app.modoDigitar = "editar"
  elseif ch == 43 then inserirNovaLinha()
  elseif code == 211 or ch == 127 then removerLinhaAtual()
  elseif ch == 114 or ch == 82 then executarCodigo(nitro)
  elseif ch == 102 or ch == 70 then corrigirErroComIA(nitro)
  elseif ch == 115 or ch == 83 then salvarDownload(nitro)
  elseif ch == 112 or ch == 80 then salvarApps(nitro)
  elseif ch == 108 or ch == 76 then carregarArquivo(nitro)
  elseif ch == 103 or ch == 71 then app.iaModo = "gerar"; chamarIA(nitro, false)
  elseif ch == 107 or ch == 75 then app.iaModo = "corrigir"; chamarIA(nitro, false)
  elseif ch == 101 or ch == 69 then app.iaModo = "explicar"; chamarIA(nitro, false)
  elseif ch == 97 or ch == 65 then aplicarRespostaIA()
  elseif ch == 116 or ch == 84 then trocarTema(nitro)
  elseif ch == 122 or ch == 90 then alternarTamanho(self, nitro)
  elseif code == 200 and app.cursorY > 1 then
    app.cursorY = app.cursorY - 1
    if app.cursorY <= app.scrollY then app.scrollY = math.max(0, app.cursorY - 1) end
  elseif code == 208 and app.cursorY < #app.linhas then
    app.cursorY = app.cursorY + 1
    if app.cursorY > app.scrollY + app._bodyH then app.scrollY = app.cursorY - app._bodyH end
  end
  return true
end

local function parseTouchArgs(self, a, b, c, d)
  local nitro, x, y, btn
  if isNitro(self) then
    nitro = self
    if isEvent(a) then x, y, btn = a.x, a.y, a.btn or a.button or b
    else x, y, btn = a, b, c end
  elseif type(self) == "number" then
    nitro, x, y, btn = app._nitro, self, a, b
  elseif isNitro(a) then
    nitro = a
    if isEvent(b) then x, y, btn = b.x, b.y, b.btn or b.button or c
    else x, y, btn = b, c, d end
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

  -- Primeiro tenta coordenadas absolutas da tela (padrao Nitro OS)
  local ax, ay = x - ox, y - oy
  if ax >= 0 and ax < w and ay >= 0 and ay < h then
    return ax, ay
  end
  -- Fallback para coordenadas ja relativas a janela
  if x >= 0 and x < w and y >= 0 and y < h then
    return x, y
  end
  return ax, ay
end

function app:onTouch(a, b, c, d)
  local nitro, x, y, btn = parseTouchArgs(self, a, b, c, d)
  if not x or not y then return false end

  local rx, ry = toRelCoords(self, x, y)
  app._lastTouch = string.format("raw(%d,%d) -> rel(%d,%d)", x, y, rx, ry)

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

-- ================= COMANDOS DE TERMINAL =================

app.commands = {
  open = function(nome)
    app.arquivo = limparNome(nome)
    salvarCfg(app._nitro, true)
    return "Arquivo alvo: " .. app.arquivo
  end,
  run = function()
    local ok = executarCodigo(app._nitro)
    return ok and "Sintaxe OK" or ("Erro Ln " .. tostring(app.erroLinha or "?"))
  end,
  save = function()
    return salvarDownload(app._nitro) and ("Salvo /Download/" .. app.arquivo) or "Falha ao salvar /Download"
  end,
  tema = function()
    trocarTema(app._nitro)
    return "Tema: " .. TEMAS[app.temaIdx].nome
  end,
  cfg = function()
    local ok = salvarCfg(app._nitro, false)
    return ok and ("Config salva em /cfg/" .. CFG_ID) or "Erro ao salvar cfg"
  end,
  debug = function()
    return "Touch: " .. app._lastTouch .. string.format(" | win(%d,%d %dx%d)", app._ox, app._oy, app._w, app._h)
  end,
}

return app
