-- name: GuicheControl
-- desc: Controla a fila e envia as chamadas ao painel pela rede
-- ver: 1.1
-- LIMITES:
-- - A fila fica em /Download/fila/. As chamadas vao ao painel pela rede (porta 5020, aberta pelo guiche para enviar).
-- - Configure o painel uma vez: /guiche painel <endereco>.
-- - Risco: vermelho (E-), amarelo (U-), verde (N-). Vermelho sai primeiro, depois amarelo, depois verde.
-- - Nao usa som: o alerta e so visual (o Painel pisca quando a chamada muda).

local DIR = "/Download/fila"
local FILA = DIR .. "/fila.txt"
local ATUAL = DIR .. "/atual.txt"
local SEQ = DIR .. "/seq.txt"

local RISCO = {
  vermelho = { letra = "E", peso = 3 },
  amarelo = { letra = "U", peso = 2 },
  verde = { letra = "N", peso = 1 },
}

-- Le um arquivo em linhas (vazio se nao existir)
local function lerLinhas(nitro, caminho)
  local t = nitro.readFile(caminho)
  local out = {}
  if type(t) == "string" then
    for l in t:gmatch("[^\n]+") do out[#out + 1] = l end
  end
  return out
end

-- Grava linhas, criando a pasta antes
local function gravarLinhas(nitro, caminho, linhas)
  nitro.mkdir("/Download")
  nitro.mkdir(DIR)
  return nitro.writeFile(caminho, table.concat(linhas, "\n") .. "\n")
end

-- Numero sequencial global (usado nos ids e como "versao" da chamada)
local function proximaSeq(nitro)
  local n = tonumber(lerLinhas(nitro, SEQ)[1]) or 0
  n = n + 1
  gravarLinhas(nitro, SEQ, { tostring(n) })
  return n
end

-- Cada linha da fila: id|risco|status|guiche|seq
local function lerFila(nitro)
  local itens = {}
  for _, l in ipairs(lerLinhas(nitro, FILA)) do
    local id, risco, status, guiche, seq = l:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if id then
      itens[#itens + 1] = { id = id, risco = risco, status = status, guiche = guiche, seq = tonumber(seq) or 0 }
    end
  end
  return itens
end

local function salvarFila(nitro, itens)
  local linhas = {}
  for _, it in ipairs(itens) do
    linhas[#linhas + 1] = table.concat({ it.id, it.risco, it.status, it.guiche, tostring(it.seq) }, "|")
  end
  return gravarLinhas(nitro, FILA, linhas)
end

-- Rede: usa a placa sem fio se existir, senao a com fio (mesma regra de portas)
local function rede(nitro)
  local n = nitro.net
  if type(n) == "table" and type(n.card) == "function" and n.card() then
    return { door = n.door, send = function(a, p, t) return n.sendDoor(a, p, t) end }, "sem fio"
  end
  local wd = nitro.wired
  if type(wd) == "table" and type(wd.card) == "function" and wd.card() then
    return { door = wd.door, send = wd.send }, "com fio"
  end
  return nil, nil
end

-- Envia uma mensagem ao painel configurado (porta 5020). Porta propria do guiche: 5021.
local function enviarPainel(nitro, texto)
  local cfg = nitro.cfg and nitro.cfg.load("painel")
  local addr = cfg and cfg.endereco
  if not addr or addr == "" then
    return false, "painel nao configurado"
  end
  local rd = rede(nitro)
  if not rd then
    return false, "sem placa de rede"
  end
  -- a API so envia por porta que o proprio app abriu: o guiche abre a 5020 (destino do painel)
  if not rd.door(5020) then
    return false, "porta 5020 recusada"
  end
  local ok, motivo = rd.send(addr, 5020, texto)
  if not ok then
    return false, motivo or "falha ao enviar"
  end
  return true
end

-- Emite uma senha nova no risco escolhido
local function emitir(nitro, risco)
  local r = RISCO[risco]
  if not r then
    return nil, "risco invalido: use vermelho, amarelo ou verde"
  end
  local seq = proximaSeq(nitro)
  local id = string.format("%s-%03d", r.letra, seq)
  local itens = lerFila(nitro)
  itens[#itens + 1] = { id = id, risco = risco, status = "espera", guiche = "-", seq = seq }
  salvarFila(nitro, itens)
  return "Senha emitida: " .. id .. " (" .. risco .. ")"
end

-- Escolhe a proxima senha em espera: maior risco primeiro, depois a mais antiga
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

-- Chama a proxima senha (ou uma especifica) para um guiche e atualiza o painel
local function chamar(nitro, guiche, idEspecifico)
  local g = tonumber(guiche)
  if not g or g < 1 or g > 99 then
    return nil, "guiche invalido: use um numero de 1 a 99"
  end
  local itens = lerFila(nitro)
  local idx
  if idEspecifico and idEspecifico ~= "" then
    for i, it in ipairs(itens) do
      if it.id == idEspecifico and it.status == "espera" then idx = i end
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
  -- o Painel le este arquivo: muda o seq quando a chamada muda
  gravarLinhas(nitro, ATUAL, { table.concat({ it.id, it.risco, it.guiche, tostring(it.seq) }, "|") })
  local okP, errP = enviarPainel(nitro, "CHAMADA|" .. it.id .. "|" .. it.risco .. "|" .. it.guiche .. "|" .. tostring(it.seq))
  return "Chamada: " .. it.id .. " no guiche " .. it.guiche .. (okP and " (enviada ao painel)" or (" (painel: " .. errP .. ")"))
end

-- Repete o alerta: grava de novo a mesma chamada com um seq novo
local function repetir(nitro)
  local atual = lerLinhas(nitro, ATUAL)[1]
  if not atual then return nil, "nada chamado ainda" end
  local id, risco, guiche = atual:match("^([^|]*)|([^|]*)|([^|]*)|")
  if not id then return nil, "chamada invalida" end
  local seq = proximaSeq(nitro)
  gravarLinhas(nitro, ATUAL, { table.concat({ id, risco, guiche, tostring(seq) }, "|") })
  local okP, errP = enviarPainel(nitro, "CHAMADA|" .. id .. "|" .. risco .. "|" .. guiche .. "|" .. tostring(seq))
  return "Alerta repetido: " .. id .. (okP and " (enviado ao painel)" or (" (painel: " .. errP .. ")"))
end

local function zerar(nitro)
  gravarLinhas(nitro, FILA, {})
  gravarLinhas(nitro, ATUAL, {})
  enviarPainel(nitro, "LIMPAR|" .. tostring(proximaSeq(nitro)))
  return "Fila zerada."
end

-- Resumo da fila para o Terminal e para a tela
local function resumo(nitro)
  local itens = lerFila(nitro)
  local cont = { vermelho = 0, amarelo = 0, verde = 0 }
  for _, it in ipairs(itens) do
    if it.status == "espera" and cont[it.risco] ~= nil then cont[it.risco] = cont[it.risco] + 1 end
  end
  return string.format("Em espera - vermelho: %d | amarelo: %d | verde: %d",
    cont.vermelho, cont.amarelo, cont.verde)
end

-- Tela do controlador
return {
  title = "GuicheControl",
  w = 56,
  h = 18,

  body = function(self, nitro)
    local c = nitro.colors
    local w, h = self.w, self.h
    -- nitro.put/rect usam coordenadas da TELA: soma a posicao da janela
    local ox, oy = self.x, self.y
    if self.guiche == nil then self.guiche = 1 end
    nitro.rect(ox, oy, w, h, c.bg)

    nitro.put(ox + 1, oy, "GUICHE CONTROL", c.accent, c.bg, 20)
    nitro.put(ox + 1, oy + 1, "Guiche: " .. self.guiche .. "   (+ / -)", c.text, c.bg, 30)

    local atual = lerLinhas(nitro, ATUAL)[1]
    nitro.rect(ox + 1, oy + 3, w - 2, 3, c.panel)
    if atual then
      local id, risco, guiche = atual:match("^([^|]*)|([^|]*)|([^|]*)|")
      nitro.put(ox + 3, oy + 4, "Chamada: " .. (id or "-") .. "   guiche " .. (guiche or "-"), c.ok, c.panel, w - 6)
    else
      nitro.put(ox + 3, oy + 4, "Nenhuma chamada ainda", c.dim, c.panel, w - 6)
    end

    nitro.put(ox + 1, oy + 7, "[1] Nova VERMELHO", c.err, c.bg, 20)
    nitro.put(ox + 1, oy + 8, "[2] Nova AMARELO", c.warn, c.bg, 20)
    nitro.put(ox + 1, oy + 9, "[3] Nova VERDE", c.ok, c.bg, 20)
    nitro.put(ox + 27, oy + 7, "[C] Chamar proxima", c.accent, c.bg, 22)
    nitro.put(ox + 27, oy + 8, "[R] Repetir alerta", c.accent, c.bg, 22)
    nitro.put(ox + 27, oy + 9, "[Z] Zerar fila", c.err, c.bg, 22)

    nitro.put(ox + 1, oy + 11, resumo(nitro), c.dim, c.bg, w - 2)
    local cfgP = nitro.cfg and nitro.cfg.load("painel")
    nitro.put(ox + 1, oy + 12, "Painel: " .. ((cfgP and cfgP.endereco) or "nao configurado"), c.dim, c.bg, w - 2)

    if self.msg then
      nitro.put(ox + 1, oy + 13, self.msg, self.msgCor or c.text, c.bg, w - 2)
    end
    nitro.put(ox + 1, oy + h - 1, "Esc sair | 1-3 emitir | C chamar | R repetir | Z zerar", c.dim, c.bg, w - 2)
  end,

  onKey = function(self, char, code, nitro)
    local nitroMsg = nil
    local ok, msg
    local ch = type(char) == "number" and string.char(char) or ""
    if code == 1 then return false end

    if ch == "1" then ok, msg = emitir(nitro, "vermelho")
    elseif ch == "2" then ok, msg = emitir(nitro, "amarelo")
    elseif ch == "3" then ok, msg = emitir(nitro, "verde")
    elseif ch == "c" or ch == "C" then ok, msg = chamar(nitro, self.guiche)
    elseif ch == "r" or ch == "R" then ok, msg = repetir(nitro)
    elseif ch == "z" or ch == "Z" then ok, msg = zerar(nitro)
    elseif ch == "+" then self.guiche = math.min(99, (self.guiche or 1) + 1)
    elseif ch == "-" then self.guiche = math.max(1, (self.guiche or 1) - 1)
    else return true end

    if ok == nil and msg then
      self.msg = msg
      self.msgCor = nil
    elseif ok then
      self.msg = ok
      self.msgCor = nil
    else
      self.msg = msg or "erro"
    end
    return true
  end,

  commands = {
    -- /guiche nova vermelho|amarelo|verde
    nova = function(args, nitro)
      local risco = (type(args) == "string" and args:match("^(%S+)")) or ""
      local r, e = emitir(nitro, risco)
      return r or e
    end,
    -- /guiche chamar 1 (ou /guiche chamar 1 E-003 para uma senha especifica)
    chamar = function(args, nitro)
      local guiche, id
      if type(args) == "string" then
        guiche, id = args:match("^(%S+)%s*(%S*)")
      end
      local r, e = chamar(nitro, guiche, id)
      return r or e
    end,
    -- /guiche painel <endereco>: define o painel que recebe as chamadas (sem argumento, mostra o atual)
    painel = function(args, nitro)
      local endereco = (type(args) == "string" and args:match("^(%S+)")) or ""
      if endereco == "" then
        local cfg = nitro.cfg and nitro.cfg.load("painel")
        return "Painel: " .. ((cfg and cfg.endereco) or "nao configurado")
      end
      if not nitro.cfg then return "Sem armazenamento de configuracao." end
      -- o ID do painel e longo (ex.: 1a2b3c4d-...). Um numero curto e porta, nao endereco.
      if #endereco < 12 or not endereco:match("^[%w%-]+$") then
        return "endereco invalido: use o ID completo que aparece no painel (nao a porta)"
      end
      nitro.cfg.save("painel", { endereco = endereco })
      return "Painel configurado: " .. endereco
    end,
    -- /guiche zerar
    zerar = function(args, nitro) return zerar(nitro) end,
    -- /guiche fila
    fila = function(args, nitro) return resumo(nitro) end,
    -- /guiche repetir
    repetir = function(args, nitro)
      local r, e = repetir(nitro)
      return r or e
    end,
  },
}
