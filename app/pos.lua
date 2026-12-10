-- name: NitroPOS
-- desc: Caixa simples: carrinho, estoque, troco e recibo em texto
-- ver: 1.0
-- LIMITES:
-- - Catalogo: /Download/pos/produtos.txt (codigo|nome|preco|estoque). Preco em reais, ex.: 12.50
-- - Recibos: /Download/pos/vendas/venda-N.txt. Nada e enviado pela rede nesta versao.
-- - Entradas: digite e aperte Enter. Ex.: "101 2" (codigo e quantidade), "desc 10" (desconto %).
-- - F1 alterna para pagamento (digite o valor recebido e Enter). F2 limpa o carrinho. Esc fecha.

local DIR = "/Download/pos"
local CATALOGO = DIR .. "/produtos.txt"
local VENDAS = DIR .. "/vendas"
local SEQ = VENDAS .. "/seq.txt"

local CATALOGO_PADRAO = {
  "101|Pao frances|0.50|200",
  "102|Cafe|3.00|80",
  "103|Refrigerante|4.50|60",
  "104|Bolo|12.00|15",
  "105|Agua|2.00|120",
}

-- Converte "12.50" em centavos (1250). Retorna nil se for invalido.
local function parseReais(txt)
  local s = tostring(txt or ""):gsub(",", ".")
  local n = tonumber(s)
  if not n or n < 0 then return nil end
  return math.floor(n * 100 + 0.5)
end

-- Formata centavos como "12,50"
local function fmt(cents)
  cents = math.floor(cents or 0)
  return string.format("%d,%02d", math.floor(cents / 100), cents % 100)
end

local function lerLinhas(nitro, caminho)
  local t = nitro.readFile(caminho)
  local out = {}
  if type(t) == "string" then
    for l in t:gmatch("[^\n]+") do out[#out + 1] = l end
  end
  return out
end

local function gravar(nitro, caminho, texto)
  nitro.mkdir("/Download")
  nitro.mkdir(DIR)
  nitro.mkdir(VENDAS)
  return nitro.writeFile(caminho, texto)
end

-- Carrega o catalogo; se nao existir, cria um de exemplo
local function carregarCatalogo(nitro)
  local linhas = lerLinhas(nitro, CATALOGO)
  if #linhas == 0 then
    gravar(nitro, CATALOGO, table.concat(CATALOGO_PADRAO, "\n") .. "\n")
    linhas = CATALOGO_PADRAO
  end
  local itens = {}
  for _, l in ipairs(linhas) do
    local cod, nome, preco, estoque = l:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if cod and cod ~= "" then
      itens[#itens + 1] = {
        cod = cod,
        nome = nome,
        preco = parseReais(preco) or 0,
        estoque = tonumber(estoque) or 0,
      }
    end
  end
  return itens
end

local function salvarCatalogo(nitro, itens)
  local linhas = {}
  for _, it in ipairs(itens) do
    linhas[#linhas + 1] = table.concat({
      it.cod, it.nome, fmt(it.preco):gsub(",", "."), tostring(it.estoque),
    }, "|")
  end
  return gravar(nitro, CATALOGO, table.concat(linhas, "\n") .. "\n")
end

local function acharProduto(itens, cod)
  for _, it in ipairs(itens) do
    if it.cod == cod then return it end
  end
  return nil
end

-- Soma o carrinho e aplica desconto (percentual)
local function totais(st)
  local sub = 0
  for _, c in ipairs(st.carrinho) do sub = sub + c.preco * c.qtd end
  local desc = math.floor(sub * (st.desc or 0) / 100 + 0.5)
  return sub, desc, sub - desc
end

local function proximoNumeroVenda(nitro)
  local n = tonumber(lerLinhas(nitro, SEQ)[1]) or 0
  n = n + 1
  gravar(nitro, SEQ, tostring(n) .. "\n")
  return n
end

-- Texto do recibo (texto puro)
local function recibo(st, numero, pago, troco)
  local sub, desc, total = totais(st)
  local l = {}
  l[#l + 1] = "NITRO POS - RECIBO"
  l[#l + 1] = "Venda: " .. string.format("%04d", numero)
  l[#l + 1] = "----------------------------------------"
  for _, c in ipairs(st.carrinho) do
    l[#l + 1] = string.format("%dx %s  %s", c.qtd, c.nome, fmt(c.preco * c.qtd))
  end
  l[#l + 1] = "----------------------------------------"
  l[#l + 1] = "Subtotal:  " .. fmt(sub)
  if desc > 0 then l[#l + 1] = "Desconto:  -" .. fmt(desc) .. " (" .. st.desc .. "%)" end
  l[#l + 1] = "TOTAL:     " .. fmt(total)
  l[#l + 1] = "Recebido:  " .. fmt(pago)
  l[#l + 1] = "Troco:     " .. fmt(troco)
  return table.concat(l, "\n") .. "\n"
end

-- Finaliza a venda: confere estoque, baixa, grava recibo e limpa o carrinho
local function finalizar(st, nitro, pago)
  if #st.carrinho == 0 then return false, "carrinho vazio" end
  local sub, desc, total = totais(st)
  if pago < total then return false, "faltam " .. fmt(total - pago) end
  for _, c in ipairs(st.carrinho) do
    local p = acharProduto(st.catalogo, c.cod)
    if not p or p.estoque < c.qtd then
      return false, "estoque insuficiente: " .. c.nome
    end
  end
  for _, c in ipairs(st.carrinho) do
    local p = acharProduto(st.catalogo, c.cod)
    p.estoque = p.estoque - c.qtd
  end
  salvarCatalogo(nitro, st.catalogo)
  local numero = proximoNumeroVenda(nitro)
  local troco = pago - total
  gravar(nitro, VENDAS .. "/venda-" .. string.format("%04d", numero) .. ".txt",
    recibo(st, numero, pago, troco))
  st.carrinho = {}
  st.desc = 0
  return true, "Venda " .. string.format("%04d", numero) .. " ok. Troco: " .. fmt(troco)
end

-- Adiciona item ao carrinho (ou soma a quantidade)
local function adicionar(st, cod, qtd)
  local p = acharProduto(st.catalogo, cod)
  if not p then return false, "codigo nao encontrado: " .. cod end
  local noCarrinho = 0
  for _, c in ipairs(st.carrinho) do
    if c.cod == cod then noCarrinho = c.qtd end
  end
  if noCarrinho + qtd > p.estoque then
    return false, "estoque: so restam " .. (p.estoque - noCarrinho) .. " de " .. p.nome
  end
  for _, c in ipairs(st.carrinho) do
    if c.cod == cod then
      c.qtd = c.qtd + qtd
      return true, "+" .. qtd .. " " .. p.nome
    end
  end
  st.carrinho[#st.carrinho + 1] = { cod = cod, nome = p.nome, preco = p.preco, qtd = qtd }
  return true, "Adicionado: " .. qtd .. " " .. p.nome
end

-- Interpreta o texto digitado no modo de itens
local function processarItem(st, nitro, texto)
  local t = texto:match("^%s*(.-)%s*$")
  if t == "" then return end
  local d = t:match("^[dD][eE][sS][cC]%s+(%d+)$")
  if d then
    local pct = tonumber(d)
    if pct > 100 then
      st.msg, st.msgCor = "desconto nao pode passar de 100%", "warn"
    else
      st.desc = pct
      st.msg, st.msgCor = "Desconto de " .. pct .. "% aplicado", "ok"
    end
    return
  end
  local cod, qtdTxt = t:match("^(%S+)%s*(%d*)$")
  if not cod then
    st.msg, st.msgCor = "formato invalido. Use: codigo quantidade", "err"
    return
  end
  local qtd = tonumber(qtdTxt) or 1
  if qtd < 1 then
    st.msg, st.msgCor = "quantidade invalida", "err"
    return
  end
  local ok, msg = adicionar(st, cod, qtd)
  st.msg, st.msgCor = msg, ok and "ok" or "err"
end

local function processarPagamento(st, nitro, texto)
  local pago = parseReais(texto)
  if not pago then
    st.msg, st.msgCor = "valor invalido. Ex.: 20.00", "err"
    return
  end
  local ok, msg = finalizar(st, nitro, pago)
  st.msg, st.msgCor = msg, ok and "ok" or "err"
  if ok then
    st.modo = "item"
  end
end

local function estado(self, nitro)
  if not self.st then
    self.st = {
      catalogo = carregarCatalogo(nitro),
      carrinho = {},
      desc = 0,
      modo = "item",
      entrada = "",
      msg = "Digite um codigo e quantidade (ex.: 101 2). F1 pagar.",
      msgCor = "dim",
    }
  end
  return self.st
end

return {
  title = "NitroPOS",
  w = 60,
  h = 20,

  body = function(self, nitro)
    local st = estado(self, nitro)
    local c = nitro.colors
    local w, h = self.w, self.h
    -- nitro.put/rect usam coordenadas da TELA: soma a posicao da janela
    local ox, oy = self.x, self.y

    nitro.rect(ox, oy, w, h, c.bg)
    nitro.rect(ox, oy, w, 1, c.panel)
    nitro.put(ox + 2, oy, "NITRO POS", c.accent, c.panel, 14)
    local modoTxt = (st.modo == "pagar") and "MODO: PAGAMENTO" or "MODO: ITENS"
    nitro.put(ox + w - #modoTxt - 2, oy, modoTxt, c.warn, c.panel, #modoTxt)

    -- Carrinho (linhas 3 ate 14)
    nitro.rect(ox + 1, oy + 2, w - 2, 12, c.panel)
    nitro.put(ox + 3, oy + 2, "QTD  PRODUTO", c.accent, c.panel, 30)
    nitro.put(ox + w - 16, oy + 2, "SUBTOTAL", c.accent, c.panel, 10)
    for i = 1, 10 do
      local it = st.carrinho[i]
      if it then
        nitro.put(ox + 3, oy + 2 + i, string.format("%3d  %s", it.qtd, it.nome), c.text, c.panel, w - 22)
        nitro.put(ox + w - 16, oy + 2 + i, fmt(it.preco * it.qtd), c.text, c.panel, 12)
      end
    end
    if #st.carrinho == 0 then
      nitro.put(ox + 3, oy + 4, "Carrinho vazio.", c.dim, c.panel, w - 6)
    end

    -- Totais (linhas 15 e 16)
    local sub, desc, total = totais(st)
    nitro.put(ox + 3, oy + 15, "Subtotal: " .. fmt(sub), c.text, c.bg, 20)
    if desc > 0 then
      nitro.put(ox + 24, oy + 15, "Desconto " .. st.desc .. "%: -" .. fmt(desc), c.warn, c.bg, 22)
    end
    nitro.put(ox + 3, oy + 16, "TOTAL: " .. fmt(total), c.ok, c.bg, 24)

    -- Entrada (linha 17)
    local rotulo = (st.modo == "pagar") and "Valor recebido: " or "Entrada: "
    nitro.rect(ox + 1, oy + 17, w - 2, 1, c.barbg)
    nitro.put(ox + 3, oy + 17, rotulo .. st.entrada .. "_", c.text, c.barbg, w - 6)

    -- Mensagem (linha 18) e atalhos (linha 19)
    local cor = c[st.msgCor or "dim"] or c.dim
    nitro.put(ox + 2, oy + 18, st.msg or "", cor, c.bg, w - 4)
    nitro.put(ox + 2, oy + h - 1, "Enter: confirmar | F1: pagar | F2: limpar | Esc: fechar", c.dim, c.bg, w - 4)
  end,

  onKey = function(self, char, code, nitro)
    local st = estado(self, nitro)
    if code == 1 then return false end

    if code == 59 then -- F1
      st.modo = (st.modo == "pagar") and "item" or "pagar"
      st.entrada = ""
      return true
    elseif code == 60 then -- F2
      st.carrinho = {}
      st.desc = 0
      st.modo = "item"
      st.msg, st.msgCor = "Carrinho limpo.", "dim"
      return true
    end

    if code == 28 or char == 13 then -- Enter
      local texto = st.entrada
      st.entrada = ""
      if st.modo == "pagar" then
        processarPagamento(st, nitro, texto)
      else
        processarItem(st, nitro, texto)
      end
      return true
    end

    if code == 14 or char == 8 then -- Backspace
      st.entrada = st.entrada:sub(1, -2)
      return true
    end

    if type(char) == "number" and char >= 32 and char <= 126 and #st.entrada < 40 then
      st.entrada = st.entrada .. string.char(char)
    end
    return true
  end,

  commands = {
    -- /pos produtos: lista o catalogo no terminal
    produtos = function(args, nitro)
      local itens = carregarCatalogo(nitro)
      local out = {}
      for _, it in ipairs(itens) do
        out[#out + 1] = it.cod .. "  " .. it.nome .. "  R$ " .. fmt(it.preco) .. "  estoque " .. it.estoque
      end
      if #out == 0 then return "Catalogo vazio." end
      return table.concat(out, "\n")
    end,
  },
}
