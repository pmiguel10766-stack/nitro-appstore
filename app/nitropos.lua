-- NitroPOS v1 - Ponto de Venda para Nitro OS (1.50 / 1.51)
-- Salvar em: /apps/nitropos.lua
-- Usa exclusivamente a API global `nitro` (makeSafeApi) e Lua 5.3 seguro.

local DIR_BASE   = "/Download/nitropos"
local DIR_VENDAS = "/Download/nitropos/vendas"
local FILE_PROD  = "/Download/nitropos/produtos.txt"

local DEFAULT_PRODUTOS = table.concat({
  "001|Cafe Expresso|5.50|20",
  "002|Pao de Queijo|4.00|30",
  "003|Suco Natural|8.50|15",
  "004|Sanduiche Natural|12.00|10",
  "005|Agua Mineral|3.00|40"
}, "\n")

-- Paleta de cores da API nitro
local C = nitro.colors or {
  bg     = 0x10141a,
  panel  = 0x1b222c,
  accent = 0x3b82f6,
  text   = 0xe5e7eb,
  dim    = 0x6b7280,
  ok     = 0x22c55e,
  warn   = 0xf59e0b,
  err    = 0xef4444,
  barbg  = 0x0b0e13
}

-- Estado da aplicacao
local state = {
  running     = true,
  dirty       = true,
  mode        = "pos", -- "pos" | "pay" | "catalog"
  produtos    = {},    -- { {codigo, nome, preco, estoque}, ... }
  selProd     = 1,
  scrollProd  = 0,
  carrinho    = {},    -- { {codigo, nome, preco, qtd}, ... }
  selCart     = 1,
  scrollCart  = 0,
  vendaSeq    = 0,
  buttons     = {},

  -- Estado do modal de pagamento
  payInput    = "",

  -- Estado do modal de cadastro/reposicao
  catField    = 1,     -- 1: codigo, 2: nome, 3: preco, 4: estoque
  catValues   = { "", "", "", "" },
  catExisting = false
}

--------------------------------------------------------------------------------
-- Utilitarios leves (Lua 5.3 puro)
--------------------------------------------------------------------------------

local function ulen(s)
  local n = 0
  for i = 1, #s do
    local b = string.byte(s, i)
    if b < 128 or b >= 192 then
      n = n + 1
    end
  end
  return n
end

local function usub(s, maxChars)
  if maxChars <= 0 then return "" end
  local count = 0
  local lastByte = 0
  for i = 1, #s do
    local b = string.byte(s, i)
    if b < 128 or b >= 192 then
      count = count + 1
      if count > maxChars then
        return string.sub(s, 1, lastByte)
      end
    end
    lastByte = i
  end
  return s
end

local function padRight(s, w)
  s = usub(tostring(s or ""), w)
  local diff = w - ulen(s)
  if diff > 0 then
    return s .. string.rep(" ", diff)
  end
  return s
end

local function padLeft(s, w)
  s = usub(tostring(s or ""), w)
  local diff = w - ulen(s)
  if diff > 0 then
    return string.rep(" ", diff) .. s
  end
  return s
end

local function trim(s)
  return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end

local function sanitizePipe(s)
  return (string.gsub(s or "", "|", "-"))
end

local function fmtMoney(v)
  return string.format("%.2f", tonumber(v) or 0)
end

local function parseMoney(s)
  local clean = string.gsub(trim(s), ",", ".")
  return tonumber(clean)
end

local function notify(msg, kind)
  if type(nitro.notify) == "function" then
    nitro.notify(msg, kind or "ok")
  end
end

--------------------------------------------------------------------------------
-- Persistencia em /Download/nitropos
--------------------------------------------------------------------------------

local function ensureDirs()
  pcall(nitro.mkdir, DIR_BASE)
  pcall(nitro.mkdir, DIR_VENDAS)
end

local function saveCatalog()
  local lines = {}
  for i = 1, #state.produtos do
    local p = state.produtos[i]
    lines[i] = string.format("%s|%s|%.2f|%d",
      sanitizePipe(p.codigo),
      sanitizePipe(p.nome),
      p.preco,
      p.estoque
    )
  end
  local ok = nitro.writeFile(FILE_PROD, table.concat(lines, "\n"))
  return ok
end

local function loadCatalog()
  local raw = nitro.readFile(FILE_PROD)
  if raw == nil then
    nitro.writeFile(FILE_PROD, DEFAULT_PRODUTOS)
    raw = DEFAULT_PRODUTOS
  end

  state.produtos = {}
  for line in string.gmatch(raw, "[^\r\n]+") do
    local cod, nome, precoStr, estStr = string.match(line, "^([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
    if cod and nome then
      table.insert(state.produtos, {
        codigo  = trim(cod),
        nome    = trim(nome),
        preco   = tonumber(precoStr) or 0,
        estoque = math.floor(tonumber(estStr) or 0)
      })
    end
  end

  if state.selProd > #state.produtos then
    state.selProd = math.max(1, #state.produtos)
  end
end

local function saveReceipt(itens, total, pago, troco)
  state.vendaSeq = state.vendaSeq + 1
  local up = 0
  if type(nitro.uptime) == "function" then
    up = math.floor(nitro.uptime())
  else
    up = state.vendaSeq
  end
  local path = string.format("%s/venda_%d.txt", DIR_VENDAS, up)
  if nitro.readFile(path) ~= nil then
    path = string.format("%s/venda_%d_%d.txt", DIR_VENDAS, up, state.vendaSeq)
  end

  local out = {
    "========================================",
    "         NITROPOS v1 - RECIBO",
    "========================================",
    string.format("Uptime: %ds", up),
    "----------------------------------------",
    "QTD  PRODUTO              UNIT    SUBTOT",
    "----------------------------------------"
  }

  for i = 1, #itens do
    local it = itens[i]
    local sub = it.preco * it.qtd
    table.insert(out, string.format("%-4s %-18s %6s %9s",
      tostring(it.qtd) .. "x",
      usub(it.nome, 18),
      fmtMoney(it.preco),
      fmtMoney(sub)
    ))
  end

  table.insert(out, "----------------------------------------")
  table.insert(out, string.format("TOTAL:                     R$ %10s", fmtMoney(total)))
  table.insert(out, string.format("VALOR PAGO:                R$ %10s", fmtMoney(pago)))
  table.insert(out, string.format("TROCO:                     R$ %10s", fmtMoney(troco)))
  table.insert(out, "========================================")
  table.insert(out, "      Obrigado pela preferencia!")
  table.insert(out, "========================================")

  local content = table.concat(out, "\n")
  if #content > 65536 then
    content = string.sub(content, 1, 65536)
  end
  nitro.writeFile(path, content)
  return path
end

--------------------------------------------------------------------------------
-- Logica do Carrinho e Catalogo
--------------------------------------------------------------------------------

local function findProdByCode(codigo)
  for i = 1, #state.produtos do
    if state.produtos[i].codigo == codigo then
      return state.produtos[i], i
    end
  end
  return nil, nil
end

local function findCartByCode(codigo)
  for i = 1, #state.carrinho do
    if state.carrinho[i].codigo == codigo then
      return state.carrinho[i], i
    end
  end
  return nil, nil
end

local function cartTotal()
  local total = 0
  for i = 1, #state.carrinho do
    local it = state.carrinho[i]
    total = total + (it.preco * it.qtd)
  end
  return total
end

local function addToCart(prodIdx)
  local p = state.produtos[prodIdx]
  if not p then return end

  local item, idx = findCartByCode(p.codigo)
  local atual = item and item.qtd or 0
  if atual + 1 > p.estoque then
    notify("Estoque insuficiente", "warn")
    return
  end

  if item then
    item.qtd = item.qtd + 1
    state.selCart = idx
  else
    table.insert(state.carrinho, {
      codigo = p.codigo,
      nome   = p.nome,
      preco  = p.preco,
      qtd    = 1
    })
    state.selCart = #state.carrinho
  end
  state.dirty = true
end

local function removeFromCart()
  if #state.carrinho == 0 then return end

  local idx = state.selCart
  if idx < 1 or idx > #state.carrinho then
    local p = state.produtos[state.selProd]
    if p then
      local _, cidx = findCartByCode(p.codigo)
      idx = cidx or 1
    else
      idx = 1
    end
  end

  local item = state.carrinho[idx]
  if not item then return end

  if item.qtd > 1 then
    item.qtd = item.qtd - 1
  else
    table.remove(state.carrinho, idx)
    if state.selCart > #state.carrinho then
      state.selCart = math.max(1, #state.carrinho)
    end
  end
  state.dirty = true
end

local function clearCart()
  if #state.carrinho == 0 then return end
  state.carrinho = {}
  state.selCart = 1
  state.scrollCart = 0
  notify("Carrinho limpo", "warn")
  state.dirty = true
end

local function openPayment()
  if #state.carrinho == 0 then
    notify("Carrinho vazio", "warn")
    return
  end
  state.payInput = ""
  state.mode = "pay"
  state.dirty = true
end

local function confirmPayment()
  local total = cartTotal()
  local pago = parseMoney(state.payInput)
  if not pago then
    notify("Informe o valor pago", "warn")
    return
  end
  if pago + 0.0001 < total then
    notify("Valor pago insuficiente", "err")
    return
  end

  -- Validar estoque antes de baixar
  for i = 1, #state.carrinho do
    local it = state.carrinho[i]
    local p = findProdByCode(it.codigo)
    if not p or p.estoque < it.qtd then
      notify("Estoque insuficiente: " .. it.nome, "err")
      return
    end
  end

  -- Abater estoque
  for i = 1, #state.carrinho do
    local it = state.carrinho[i]
    local p = findProdByCode(it.codigo)
    p.estoque = p.estoque - it.qtd
  end

  local troco = math.max(0, pago - total)
  saveCatalog()
  saveReceipt(state.carrinho, total, pago, troco)

  state.carrinho = {}
  state.selCart = 1
  state.scrollCart = 0
  state.payInput = ""
  state.mode = "pos"
  state.dirty = true
  notify("Venda concluida! Troco: R$ " .. fmtMoney(troco), "ok")
end

local function openCatalogModal(prefillSelected)
  state.catField = 1
  state.catExisting = false
  if prefillSelected and state.produtos[state.selProd] then
    local p = state.produtos[state.selProd]
    state.catValues = { p.codigo, p.nome, fmtMoney(p.preco), tostring(p.estoque) }
    state.catExisting = true
  else
    state.catValues = { "", "", "", "" }
  end
  state.mode = "catalog"
  state.dirty = true
end

local function syncCatalogCodeLookup()
  local cod = trim(state.catValues[1])
  local p = findProdByCode(cod)
  if p then
    state.catExisting = true
    state.catValues[2] = p.nome
    state.catValues[3] = fmtMoney(p.preco)
    state.catValues[4] = tostring(p.estoque)
  else
    state.catExisting = false
  end
end

local function saveCatalogModal()
  local cod   = sanitizePipe(trim(state.catValues[1]))
  local nome  = sanitizePipe(trim(state.catValues[2]))
  local preco = parseMoney(state.catValues[3])
  local est   = tonumber(trim(state.catValues[4]))

  if cod == "" or nome == "" then
    notify("Codigo e nome obrigatorios", "err")
    return
  end
  if not preco or preco < 0 then
    notify("Preco invalido", "err")
    return
  end
  if not est or est < 0 then
    notify("Estoque invalido", "err")
    return
  end
  est = math.floor(est)

  local existing, idx = findProdByCode(cod)
  if existing then
    existing.nome    = nome
    existing.preco   = preco
    existing.estoque = est
    state.selProd    = idx
    -- Atualiza nome/preco no carrinho se estiver la
    local cItem = findCartByCode(cod)
    if cItem then
      cItem.nome  = nome
      cItem.preco = preco
    end
  else
    table.insert(state.produtos, {
      codigo  = cod,
      nome    = nome,
      preco   = preco,
      estoque = est
    })
    state.selProd = #state.produtos
  end

  saveCatalog()
  state.mode = "pos"
  state.dirty = true
  notify("Produto salvo no catalogo!", "ok")
end

--------------------------------------------------------------------------------
-- Renderizacao da Interface (adaptavel a nitro.width / nitro.height)
--------------------------------------------------------------------------------

local function addButton(x1, y1, x2, y2, fn)
  table.insert(state.buttons, {
    x1 = x1, y1 = y1, x2 = x2, y2 = y2, fn = fn
  })
end

local function drawButton(x, y, label, fg, bg, fn)
  local w = ulen(label)
  nitro.rect(x, y, w, 1, bg)
  nitro.put(x, y, label, fg, bg)
  addButton(x, y, x + w - 1, y, fn)
  return x + w
end

local function drawHeader(W)
  nitro.rect(1, 1, W, 1, C.barbg)
  nitro.put(2, 1, "NitroPOS v1", C.accent, C.barbg)
  if W >= 45 then
    nitro.put(15, 1, "| Caixa & Estoque", C.dim, C.barbg)
  end

  local sairLbl = "[Sair]"
  local sx = W - ulen(sairLbl)
  drawButton(sx, 1, sairLbl, C.text, C.err, function()
    state.running = false
  end)

  local catLbl = "[+Produto/Repor]"
  local cx = sx - ulen(catLbl) - 1
  if cx > 20 then
    drawButton(cx, 1, catLbl, C.text, C.accent, function()
      openCatalogModal(false)
    end)
  end
end

local function drawFooter(W, H)
  nitro.rect(1, H, W, 1, C.barbg)
  local help
  if state.mode == "pos" then
    help = "Setas/Clique:Sel  Enter/+:Add  -/Del:Rem  C:Limpar  F:Pagar  N:Prod  ESC:Sair"
  elseif state.mode == "pay" then
    help = "0-9/.:Valor  Backspace:Apagar  Enter:Confirmar  ESC:Voltar"
  else
    help = "Tab/Setas:Campo  Enter:Avancar/Salvar  ESC:Cancelar"
  end
  nitro.put(2, H, usub(help, W - 2), C.dim, C.barbg)
end

local function drawPos(W, H)
  local bodyY = 2
  local bodyH = H - 2
  local leftW = math.floor(W * 0.54)
  if leftW < 26 then leftW = math.floor(W / 2) end
  local rightX = leftW + 2
  local rightW = W - rightX

  -- Painel Esquerdo: Catalogo
  nitro.rect(1, bodyY, leftW, bodyH, C.panel)
  nitro.box(1, bodyY, leftW, bodyH, C.dim, C.panel)
  nitro.rect(1, bodyY, leftW, 1, C.barbg)
  nitro.put(3, bodyY, string.format("CATALOGO (%d itens)", #state.produtos), C.accent, C.barbg)

  -- Cabecalho da tabela esquerda
  local listY = bodyY + 2
  local listH = bodyH - 3
  if listH < 1 then listH = 1 end

  local colCod  = 5
  local colEst  = 5
  local colPrec = 8
  local colNome = math.max(6, leftW - colCod - colEst - colPrec - 6)

  local hdrLeft = padRight("COD", colCod) .. " " ..
                  padRight("PRODUTO", colNome) .. " " ..
                  padLeft("PRECO", colPrec) .. " " ..
                  padLeft("EST", colEst)
  nitro.put(2, bodyY + 1, usub(hdrLeft, leftW - 2), C.dim, C.panel)

  -- Ajuste de scroll catalogo
  if state.selProd < 1 then state.selProd = 1 end
  if #state.produtos > 0 and state.selProd > #state.produtos then
    state.selProd = #state.produtos
  end
  if state.selProd - 1 < state.scrollProd then
    state.scrollProd = math.max(0, state.selProd - 1)
  elseif state.selProd > state.scrollProd + listH then
    state.scrollProd = state.selProd - listH
  end

  for row = 1, listH do
    local idx = state.scrollProd + row
    local y = listY + row - 1
    local p = state.produtos[idx]
    if p then
      local isSel = (idx == state.selProd)
      local rbg = isSel and C.accent or C.panel
      local rfg = isSel and C.barbg or C.text
      if not isSel and p.estoque <= 0 then
        rfg = C.err
      elseif not isSel and p.estoque <= 3 then
        rfg = C.warn
      end

      nitro.rect(2, y, leftW - 2, 1, rbg)
      local line = padRight(p.codigo, colCod) .. " " ..
                   padRight(p.nome, colNome) .. " " ..
                   padLeft(fmtMoney(p.preco), colPrec) .. " " ..
                   padLeft(tostring(p.estoque), colEst)
      nitro.put(2, y, usub(line, leftW - 2), rfg, rbg)

      local capturedIdx = idx
      addButton(2, y, leftW - 1, y, function()
        if state.selProd == capturedIdx then
          addToCart(capturedIdx)
        else
          state.selProd = capturedIdx
          state.dirty = true
        end
      end)
    end
  end

  -- Painel Direito: Carrinho
  nitro.rect(rightX, bodyY, rightW, bodyH, C.panel)
  nitro.box(rightX, bodyY, rightW, bodyH, C.dim, C.panel)
  nitro.rect(rightX, bodyY, rightW, 1, C.barbg)
  nitro.put(rightX + 2, bodyY, "CARRINHO ATUAL", C.accent, C.barbg)

  local cListY = bodyY + 2
  local cListH = math.max(1, bodyH - 6)
  local cColQtd = 4
  local cColSub = 9
  local cColNom = math.max(6, rightW - cColQtd - cColSub - 4)

  local hdrRight = padRight("QTD", cColQtd) .. " " ..
                   padRight("ITEM", cColNom) .. " " ..
                   padLeft("SUBTOT", cColSub)
  nitro.put(rightX + 1, bodyY + 1, usub(hdrRight, rightW - 2), C.dim, C.panel)

  if #state.carrinho == 0 then
    nitro.put(rightX + 2, cListY + 1, "(Carrinho vazio)", C.dim, C.panel)
  else
    if state.selCart > #state.carrinho then state.selCart = #state.carrinho end
    if state.selCart < 1 then state.selCart = 1 end
    if state.selCart - 1 < state.scrollCart then
      state.scrollCart = math.max(0, state.selCart - 1)
    elseif state.selCart > state.scrollCart + cListH then
      state.scrollCart = state.selCart - cListH
    end

    for row = 1, cListH do
      local idx = state.scrollCart + row
      local y = cListY + row - 1
      local it = state.carrinho[idx]
      if it then
        local isSel = (idx == state.selCart)
        local rbg = isSel and C.barbg or C.panel
        local rfg = isSel and C.accent or C.text
        nitro.rect(rightX + 1, y, rightW - 2, 1, rbg)
        local line = padRight(tostring(it.qtd) .. "x", cColQtd) .. " " ..
                     padRight(it.nome, cColNom) .. " " ..
                     padLeft(fmtMoney(it.preco * it.qtd), cColSub)
        nitro.put(rightX + 1, y, usub(line, rightW - 2), rfg, rbg)

        local capturedCIdx = idx
        addButton(rightX + 1, y, rightX + rightW - 2, y, function()
          state.selCart = capturedCIdx
          state.dirty = true
        end)
      end
    end
  end

  -- Total e Botoes de Acao no Painel Direito
  local totalY = bodyY + bodyH - 3
  local btnY   = bodyY + bodyH - 2
  nitro.rect(rightX + 1, totalY, rightW - 2, 1, C.barbg)
  local totalStr = "TOTAL: R$ " .. fmtMoney(cartTotal())
  nitro.put(rightX + 2, totalY, usub(totalStr, rightW - 3), C.ok, C.barbg)

  local bx = rightX + 2
  bx = drawButton(bx, btnY, "[+Add]", C.barbg, C.ok, function()
    addToCart(state.selProd)
  end) + 1
  bx = drawButton(bx, btnY, "[-Rem]", C.text, C.warn, function()
    removeFromCart()
  end) + 1
  bx = drawButton(bx, btnY, "[C:Limpar]", C.text, C.err, function()
    clearCart()
  end) + 1
  if bx + 10 <= rightX + rightW then
    drawButton(bx, btnY, "[F:Pagar]", C.barbg, C.accent, function()
      openPayment()
    end)
  else
    drawButton(rightX + 2, btnY - 1, "[F:Finalizar]", C.barbg, C.accent, function()
      openPayment()
    end)
  end
end

local function drawPayModal(W, H)
  local mw = math.min(46, W - 4)
  local mh = math.min(13, H - 4)
  local mx = math.floor((W - mw) / 2) + 1
  local my = math.floor((H - mh) / 2) + 1

  nitro.rect(mx, my, mw, mh, C.panel)
  nitro.box(mx, my, mw, mh, C.accent, C.panel)
  nitro.rect(mx, my, mw, 1, C.accent)
  nitro.put(mx + 2, my, "FINALIZAR VENDA - PAGAMENTO", C.barbg, C.accent)

  local total = cartTotal()
  local pago  = parseMoney(state.payInput) or 0
  local troco = pago - total

  nitro.put(mx + 3, my + 2, "Total a Pagar : R$ " .. fmtMoney(total), C.text, C.panel)
  nitro.put(mx + 3, my + 4, "Valor Pago    : R$ ", C.text, C.panel)

  local inpX = mx + 22
  local inpW = math.max(8, mw - 25)
  nitro.rect(inpX, my + 4, inpW, 1, C.barbg)
  nitro.put(inpX, my + 4, usub(state.payInput .. "_", inpW), C.accent, C.barbg)

  local trocoLabel = "Troco         : R$ "
  if state.payInput == "" then
    nitro.put(mx + 3, my + 6, trocoLabel .. "0.00", C.dim, C.panel)
  elseif troco >= 0 then
    nitro.put(mx + 3, my + 6, trocoLabel .. fmtMoney(troco), C.ok, C.panel)
  else
    nitro.put(mx + 3, my + 6, "Falta         : R$ " .. fmtMoney(-troco), C.err, C.panel)
  end

  local by = my + mh - 2
  local bx = mx + 3
  bx = drawButton(bx, by, "[Confirmar]", C.barbg, C.ok, function()
    confirmPayment()
  end) + 2
  bx = drawButton(bx, by, "[Exato]", C.text, C.accent, function()
    state.payInput = fmtMoney(total)
    state.dirty = true
  end) + 2
  drawButton(bx, by, "[Cancelar]", C.text, C.err, function()
    state.mode = "pos"
    state.dirty = true
  end)
end

local function drawCatalogModal(W, H)
  local mw = math.min(50, W - 4)
  local mh = math.min(15, H - 4)
  local mx = math.floor((W - mw) / 2) + 1
  local my = math.floor((H - mh) / 2) + 1

  nitro.rect(mx, my, mw, mh, C.panel)
  nitro.box(mx, my, mw, mh, C.accent, C.panel)
  nitro.rect(mx, my, mw, 1, C.accent)

  local title = state.catExisting and "CATALOGO - REPOR / EDITAR" or "CATALOGO - NOVO PRODUTO"
  nitro.put(mx + 2, my, usub(title, mw - 4), C.barbg, C.accent)

  local labels = { "Codigo :", "Nome   :", "Preco  :", "Estoque:" }
  local inpX = mx + 12
  local inpW = math.max(10, mw - 15)

  for i = 1, 4 do
    local fy = my + 1 + (i * 2)
    local active = (state.catField == i)
    nitro.put(mx + 3, fy, labels[i], active and C.accent or C.text, C.panel)

    local fbg = active and C.barbg or C.bg
    local ffg = active and C.accent or C.text
    nitro.rect(inpX, fy, inpW, 1, fbg)
    local txt = state.catValues[i] .. (active and "_" or "")
    nitro.put(inpX, fy, usub(txt, inpW), ffg, fbg)

    local capturedF = i
    addButton(inpX, fy, inpX + inpW - 1, fy, function()
      state.catField = capturedF
      state.dirty = true
    end)
  end

  local by = my + mh - 2
  local bx = mx + 3
  bx = drawButton(bx, by, "[Salvar]", C.barbg, C.ok, function()
    saveCatalogModal()
  end) + 2
  drawButton(bx, by, "[Cancelar]", C.text, C.err, function()
    state.mode = "pos"
    state.dirty = true
  end)
end

local function draw()
  local W = nitro.width or 80
  local H = nitro.height or 25
  state.buttons = {}

  nitro.rect(1, 1, W, H, C.bg)
  drawHeader(W)

  if state.mode == "pos" then
    drawPos(W, H)
  elseif state.mode == "pay" then
    drawPos(W, H)
    drawPayModal(W, H)
  elseif state.mode == "catalog" then
    drawPos(W, H)
    drawCatalogModal(W, H)
  end

  drawFooter(W, H)
  state.dirty = false
end

--------------------------------------------------------------------------------
-- Tratamento de Eventos
--------------------------------------------------------------------------------

local function handleTouch(x, y)
  for i = #state.buttons, 1, -1 do
    local b = state.buttons[i]
    if x >= b.x1 and x <= b.x2 and y >= b.y1 and y <= b.y2 then
      b.fn()
      return
    end
  end
end

local function handleKeyPos(char, code)
  -- ESC sai do aplicativo
  if char == 27 or code == 1 then
    state.running = false
    return
  end

  -- Setas cima / baixo no catalogo
  if code == 200 then
    if state.selProd > 1 then
      state.selProd = state.selProd - 1
      state.dirty = true
    end
    return
  elseif code == 208 then
    if state.selProd < #state.produtos then
      state.selProd = state.selProd + 1
      state.dirty = true
    end
    return
  end

  -- Adicionar (+ ou Enter)
  if char == 43 or char == 13 or code == 28 then
    addToCart(state.selProd)
    return
  end

  -- Remover (- ou Delete)
  if char == 45 or code == 211 or char == 127 then
    removeFromCart()
    return
  end

  -- Limpar carrinho (C / c)
  if char == 67 or char == 99 then
    clearCart()
    return
  end

  -- Finalizar venda (F / f)
  if char == 70 or char == 102 then
    openPayment()
    return
  end

  -- Cadastrar / repor produto (N / n / Tab)
  if char == 78 or char == 110 or char == 9 or code == 15 then
    openCatalogModal(false)
    return
  end

  -- Selecao rapida por numero 1..9
  if char >= 49 and char <= 57 then
    local idx = char - 48
    if idx <= #state.produtos then
      state.selProd = idx
      state.dirty = true
    end
  end
end

local function handleKeyPay(char, code)
  if char == 27 or code == 1 then
    state.mode = "pos"
    state.dirty = true
    return
  end

  if char == 13 or code == 28 then
    confirmPayment()
    return
  end

  if char == 8 or code == 14 then
    if #state.payInput > 0 then
      state.payInput = string.sub(state.payInput, 1, #state.payInput - 1)
      state.dirty = true
    end
    return
  end

  if (char >= 48 and char <= 57) or char == 46 or char == 44 then
    local ch = (char == 44) and "." or string.char(char)
    if ch == "." and string.find(state.payInput, "%.") then
      return
    end
    if #state.payInput < 12 then
      state.payInput = state.payInput .. ch
      state.dirty = true
    end
  end
end

local function handleKeyCatalog(char, code)
  if char == 27 or code == 1 then
    state.mode = "pos"
    state.dirty = true
    return
  end

  -- Navegacao entre campos (Tab, Up, Down)
  if char == 9 or code == 15 or code == 208 then
    state.catField = (state.catField % 4) + 1
    state.dirty = true
    return
  elseif code == 200 then
    state.catField = ((state.catField - 2) % 4) + 1
    state.dirty = true
    return
  end

  -- Enter avanca campo ou salva no ultimo
  if char == 13 or code == 28 then
    if state.catField < 4 then
      state.catField = state.catField + 1
      state.dirty = true
    else
      saveCatalogModal()
    end
    return
  end

  -- Backspace
  if char == 8 or code == 14 then
    local val = state.catValues[state.catField]
    if #val > 0 then
      -- Remove ultimo caractere UTF-8 de forma segura
      local i = #val
      while i > 1 and (string.byte(val, i) >= 128 and string.byte(val, i) < 192) do
        i = i - 1
      end
      state.catValues[state.catField] = string.sub(val, 1, i - 1)
      if state.catField == 1 then
        syncCatalogCodeLookup()
      end
      state.dirty = true
    end
    return
  end

  -- Entrada de texto imprimivel
  if char >= 32 and char <= 126 then
    local ch = string.char(char)
    if ch == "|" then return end
    local f = state.catField

    if f == 3 then -- Preco: apenas digitos e ponto/virgula
      if not ((char >= 48 and char <= 57) or char == 46 or char == 44) then return end
      if ch == "," then ch = "." end
      if ch == "." and string.find(state.catValues[3], "%.") then return end
    elseif f == 4 then -- Estoque: apenas digitos
      if not (char >= 48 and char <= 57) then return end
    end

    if #state.catValues[f] < 32 then
      state.catValues[f] = state.catValues[f] .. ch
      if f == 1 then
        syncCatalogCodeLookup()
      end
      state.dirty = true
    end
  end
end

--------------------------------------------------------------------------------
-- Inicializacao e Loop Principal
--------------------------------------------------------------------------------

ensureDirs()
loadCatalog()

while state.running do
  if state.dirty then
    draw()
  end

  local ev, a, b, c, d = nitro.pull(0.5)
  if ev == "touch" and a and b then
    handleTouch(a, b)
  elseif ev == "key_down" and a and b then
    if state.mode == "pos" then
      handleKeyPos(a, b)
    elseif state.mode == "pay" then
      handleKeyPay(a, b)
    elseif state.mode == "catalog" then
      handleKeyCatalog(a, b)
    end
  end
end

nitro.rect(1, 1, nitro.width or 80, nitro.height or 25, C.bg)
