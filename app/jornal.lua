-- name: Jornal
-- desc: Boletim de avisos, releases e changelogs (feed local em /Download/jornal/feed.txt)
-- ver: 1.0
-- LIMITES:
-- - Le so /Download/jornal/feed.txt. Nao executa nada do arquivo: e texto puro validado.
-- - Formato: blocos separados por linha "---". Campos: id, tipo, data, versao, resumo.
--   tipo: aviso, update, release, changelog, evento. resumo: ate 4 linhas de ate 56 caracteres.
-- - Guarda so os ids lidos em /cfg/jornal (cfg). Mantem os 30 itens mais recentes.
-- - Teclas: setas escolhem; 1-5 filtram (Tudo, Release, Changelog, Aviso, Evento);
--   Enter abre; Esc volta ou fecha; PageUp/PageDown rolam o texto.

local ARQ = "/Download/jornal/feed.txt"
local MAX_ITENS = 30
local TIPOS = { aviso = true, update = true, release = true, changelog = true, evento = true }
local FILTROS = { "Tudo", "release", "changelog", "aviso", "evento" }

-- Valida um bloco. Devolve a entrada ou nil e o motivo.
local function validarBloco(campos)
  local e = { resumo = {} }
  if not campos.id or not campos.id:match("^[%w_%-]+$") or #campos.id > 20 then
    return nil, "id invalido"
  end
  if not TIPOS[campos.tipo or ""] then return nil, "tipo invalido (" .. tostring(campos.tipo) .. ")" end
  e.id, e.tipo = campos.id, campos.tipo
  e.data = campos.data or "-"
  e.versao = campos.versao or ""
  for _, linha in ipairs(campos.resumo) do
    if #linha > 56 then linha = linha:sub(1, 56) end
    table.insert(e.resumo, linha)
  end
  if #e.resumo == 0 then return nil, "sem resumo" end
  if #e.resumo > 4 then
    for i = #e.resumo, 5, -1 do table.remove(e.resumo, i) end
  end
  return e
end

-- Le o texto do feed, bloco por bloco. So aceita linhas "campo: valor".
local function lerFeed(texto)
  local entradas, recusados = {}, 0
  local atual = { resumo = {} }
  local function fechar()
    if atual.id or atual.tipo or #atual.resumo > 0 then
      local e, motivo = validarBloco(atual)
      if e then table.insert(entradas, e) else recusados = recusados + 1 end
    end
    atual = { resumo = {} }
  end
  for linha in (texto .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    linha = linha:match("^%s*(.-)%s*$")
    if linha == "---" then
      fechar()
    elseif linha ~= "" then
      local campo, valor = linha:match("^(%a+):%s*(.*)$")
      if campo == "resumo" then
        table.insert(atual.resumo, valor)
      elseif campo == "id" or campo == "tipo" or campo == "data" or campo == "versao" then
        atual[campo] = valor
      else
        recusados = recusados + 1
      end
    end
  end
  fechar()
  -- mantem so os mais recentes (os ultimos do arquivo)
  while #entradas > MAX_ITENS do table.remove(entradas, 1) end
  -- mais recentes primeiro
  local ordem = {}
  for i = #entradas, 1, -1 do table.insert(ordem, entradas[i]) end
  return ordem, recusados
end

local function lidosDoCfg(nitro)
  local ok, dados = pcall(function() return nitro.cfg.load("jornal") end)
  local set = {}
  if ok and type(dados) == "table" and type(dados.lidos) == "string" then
    for id in dados.lidos:gmatch("[^,]+") do set[id] = true end
  end
  return set
end

local function salvarLidos(nitro, set)
  local ids = {}
  for id in pairs(set) do table.insert(ids, id) end
  table.sort(ids)
  pcall(function() nitro.cfg.save("jornal", { lidos = table.concat(ids, ",") }) end)
end

local function carregar(self, nitro)
  self.lidos = lidosDoCfg(nitro)
  local ok, texto = pcall(nitro.readFile, ARQ)
  if not ok or type(texto) ~= "string" then
    self.itens, self.recusados = {}, 0
    self.msg, self.msgCor = "Sem feed em " .. ARQ, "dim"
    return
  end
  self.itens, self.recusados = lerFeed(texto)
  self.msg = (self.recusados > 0) and (self.recusados .. " bloco(s) recusado(s)") or "Feed carregado."
  self.msgCor = (self.recusados > 0) and "warn" or "dim"
end

-- Itens visiveis conforme o filtro atual
local function visiveis(self)
  local lista = {}
  local filtro = FILTROS[self.filtro]
  for _, e in ipairs(self.itens or {}) do
    if filtro == "Tudo" or e.tipo == filtro then table.insert(lista, e) end
  end
  return lista
end

local function naoLidos(self)
  local n = 0
  for _, e in ipairs(self.itens or {}) do
    if not self.lidos[e.id] then n = n + 1 end
  end
  return n
end

return {
  title = "Jornal",
  w = 60,
  h = 22,

  body = function(self, nitro)
    if self.itens == nil then
      self.filtro, self.sel, self.view, self.rolagem = 1, 1, "lista", 0
      carregar(self, nitro)
    end
    if type(nitro) ~= "table" or type(nitro.colors) ~= "table" then return end
    local c = nitro.colors
    local w, h = self.w, self.h
    local ox, oy = self.x, self.y
    nitro.rect(ox, oy, w, h, c.bg)
    nitro.rect(ox, oy, w, 1, c.panel)
    nitro.put(ox + 2, oy, "JORNAL", c.accent, c.panel, 10)
    local resumo = naoLidos(self) .. " nao lido(s)"
    nitro.put(ox + w - #resumo - 2, oy, resumo, c.warn, c.panel, #resumo)

    if self.view == "leitura" and self.item then
      local e = self.item
      nitro.put(ox + 2, oy + 2, "[" .. e.tipo:upper() .. "]  " .. e.data .. "  " .. e.versao, c.accent, c.bg, w - 4)
      nitro.put(ox + 2, oy + 3, "id: " .. e.id, c.dim, c.bg, w - 4)
      local y = oy + 5
      for _, l in ipairs(e.resumo) do
        nitro.put(ox + 2, y, l, c.text, c.bg, w - 4)
        y = y + 1
      end
      nitro.put(ox + 2, oy + h - 2, "Esc volta", c.dim, c.bg, w - 4)
      return
    end

    -- filtros
    local x = ox + 2
    for i, nome in ipairs(FILTROS) do
      local txt = " " .. i .. " " .. nome .. " "
      nitro.put(x, oy + 2, txt, (i == self.filtro) and c.bg or c.text, (i == self.filtro) and c.accent or c.panel, #txt)
      x = x + #txt + 1
    end

    local lista = visiveis(self)
    if #lista == 0 then
      nitro.put(ox + 2, oy + 5, "Nenhum item neste filtro.", c.dim, c.bg, w - 4)
    end
    if self.sel > #lista then self.sel = math.max(1, #lista) end
    local area = h - 9
    local ini = math.max(1, self.sel - area + 1)
    for i = ini, math.min(#lista, ini + area - 1) do
      local e = lista[i]
      local y = oy + 4 + (i - ini)
      local bg = (i == self.sel) and c.barbg or c.bg
      nitro.rect(ox + 1, y, w - 2, 1, bg)
      local marca = self.lidos[e.id] and "  " or "! "
      local linha = marca .. e.tipo:upper() .. "  " .. e.data .. "  " .. e.versao .. "  " .. (e.resumo[1] or "")
      nitro.put(ox + 2, y, linha, self.lidos[e.id] and c.dim or c.text, bg, w - 4)
    end

    nitro.put(ox + 2, oy + h - 3, self.msg or "", c[self.msgCor or "dim"] or c.dim, c.bg, w - 4)
    nitro.put(ox + 2, oy + h - 1, "Setas | Enter abre | 1-5 filtra | Esc fecha", c.dim, c.bg, w - 4)
  end,

  onKey = function(self, char, code, nitro)
    if self.itens == nil then carregar(self, nitro) end
    if code == 1 then
      if self.view == "leitura" then
        self.view, self.item = "lista", nil
        return true
      end
      return false
    end
    if self.view == "leitura" then return true end

    local lista = visiveis(self)
    if code == 200 then self.sel = math.max(1, self.sel - 1)
    elseif code == 208 then self.sel = math.min(math.max(1, #lista), self.sel + 1)
    elseif code == 28 or char == 13 then
      local e = lista[self.sel]
      if e then
        self.item, self.view = e, "leitura"
        self.lidos[e.id] = true
        salvarLidos(nitro, self.lidos)
      end
    elseif type(char) == "number" and char >= 49 and char <= 53 then
      self.filtro, self.sel = char - 48, 1
    end
    return true
  end,
}
