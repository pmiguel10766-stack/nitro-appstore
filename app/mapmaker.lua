-- name: Nitro MapMaker
-- desc: Editor de mapas 16x16 para o Raycaster 3D (paredes, corredores e inicio)
-- ver: 0.1
-- LIMITES:
-- - Grade fixa 16 x 16. Paredes externas sao sempre '#' e nao podem ser apagadas.
-- - Salva e abre /Download/mapas/mapa.txt (o mesmo arquivo que o Raycaster 3D le).
-- - Antes de salvar: exatamente um 'P' e pelo menos uma area livre alcancavel a partir dele.
-- - Teclas: setas movem; '#' parede; '.' corredor; 'P' inicio; Backspace/Delete apaga
--   (vira corredor); F2 salva (checa antes); F3 abre; Esc fecha.

local N = 16
local DIR = "/Download/mapas"
local ARQ = DIR .. "/mapa.txt"

local function criarGrade()
  local g = {}
  for y = 1, N do
    g[y] = {}
    for x = 1, N do
      local borda = (x == 1 or x == N or y == 1 or y == N)
      g[y][x] = borda and "#" or "."
    end
  end
  g[2][2] = "P"
  return g
end

-- Converte a grade em texto (uma linha por linha do mapa)
local function paraTexto(g)
  local linhas = {}
  for y = 1, N do linhas[y] = table.concat(g[y]) end
  return table.concat(linhas, "\n") .. "\n"
end

-- Le um texto de mapa para a grade. Devolve a grade ou nil e o motivo.
local function deTexto(texto)
  local linhas = {}
  for l in (texto .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    if l ~= "" then table.insert(linhas, l) end
  end
  if #linhas ~= N then return nil, "o arquivo precisa ter " .. N .. " linhas" end
  local g = {}
  for y = 1, N do
    if #linhas[y] ~= N then return nil, "linha " .. y .. " nao tem " .. N .. " colunas" end
    if linhas[y]:find("[^#%.P]") then return nil, "caractere invalido na linha " .. y end
    g[y] = {}
    for x = 1, N do g[y][x] = linhas[y]:sub(x, x) end
  end
  return g
end

local function ehBorda(x, y)
  return x == 1 or x == N or y == 1 or y == N
end

-- Confere antes de salvar: um P, borda fechada e area livre alcancavel
local function validar(g)
  local px, py, contaP = nil, nil, 0
  for y = 1, N do
    for x = 1, N do
      if g[y][x] == "P" then
        contaP = contaP + 1
        px, py = x, y
      end
    end
  end
  if contaP ~= 1 then return false, "precisa de exatamente um P (inicio)" end
  for x = 1, N do
    if g[1][x] ~= "#" or g[N][x] ~= "#" then return false, "borda externa aberta" end
  end
  for y = 1, N do
    if g[y][1] ~= "#" or g[y][N] ~= "#" then return false, "borda externa aberta" end
  end

  -- busca em largura a partir do P, andando so por casas que nao sao parede
  local visto, fila, alcancaveis = {}, { { px, py } }, 0
  visto[py * 100 + px] = true
  local i = 1
  while fila[i] do
    local x, y = fila[i][1], fila[i][2]
    i = i + 1
    local vizinhos = { { x + 1, y }, { x - 1, y }, { x, y + 1 }, { x, y - 1 } }
    for _, v in ipairs(vizinhos) do
      local nx, ny = v[1], v[2]
      if nx >= 1 and nx <= N and ny >= 1 and ny <= N then
        local chave = ny * 100 + nx
        if not visto[chave] and g[ny][nx] ~= "#" then
          visto[chave] = true
          table.insert(fila, { nx, ny })
          if g[ny][nx] == "." then alcancaveis = alcancaveis + 1 end
        end
      end
    end
  end
  if alcancaveis < 1 then return false, "o inicio nao alcanca nenhuma area livre" end
  return true, alcancaveis
end

local function garantirPastas(nitro)
  nitro.mkdir("/Download")
  nitro.mkdir(DIR)
end

local function salvar(self, nitro)
  local ok, info = validar(self.grade)
  if not ok then
    self.msg, self.msgCor = "Nao salvo: " .. info, "err"
    return
  end
  garantirPastas(nitro)
  local gravou = nitro.writeFile(ARQ, paraTexto(self.grade))
  if gravou == true then
    self.msg, self.msgCor = "Salvo em " .. ARQ .. " (" .. info .. " casas livres)", "ok"
  else
    self.msg, self.msgCor = "Falha ao gravar o arquivo", "err"
  end
end

local function abrir(self, nitro)
  local ok, texto = pcall(nitro.readFile, ARQ)
  if not ok or type(texto) ~= "string" then
    self.msg, self.msgCor = "Nenhum mapa salvo ainda (" .. ARQ .. ")", "warn"
    return
  end
  local g, motivo = deTexto(texto)
  if not g then
    self.msg, self.msgCor = "Arquivo invalido: " .. motivo, "err"
    return
  end
  self.grade = g
  self.msg, self.msgCor = "Mapa aberto", "ok"
end

-- Coloca um caractere na casa do cursor, respeitando as regras
local function pintar(self, ch)
  local x, y = self.cx, self.cy
  if ehBorda(x, y) then
    self.msg, self.msgCor = "Paredes externas sao fixas.", "warn"
    return
  end
  if ch == "P" then
    for yy = 1, N do
      for xx = 1, N do
        if self.grade[yy][xx] == "P" then self.grade[yy][xx] = "." end
      end
    end
  end
  self.grade[y][x] = ch
  self.msg, self.msgCor = "", "dim"
end

return {
  title = "Nitro MapMaker",
  w = 60,
  h = 22,

  body = function(self, nitro)
    if self.grade == nil then
      self.grade = criarGrade()
      self.cx, self.cy = 2, 2
      self.msg, self.msgCor = "Monte o mapa. F2 salva, F3 abre.", "dim"
    end
    if type(nitro) ~= "table" or type(nitro.colors) ~= "table" then return end
    local c = nitro.colors
    local w, h = self.w, self.h
    local ox, oy = self.x, self.y

    nitro.rect(ox, oy, w, h, c.bg)
    nitro.rect(ox, oy, w, 1, c.panel)
    nitro.put(ox + 2, oy, "NITRO MAPMAKER 0.1", c.accent, c.panel, 24)
    nitro.put(ox + w - 14, oy, N .. " x " .. N, c.dim, c.panel, 12)

    -- grade: cada casa ocupa 2 colunas (caractere + espaco)
    for y = 1, N do
      for x = 1, N do
        local ch = self.grade[y][x]
        local fg, bg = c.dim, c.bg
        if ch == "#" then fg, bg = c.text, c.panel
        elseif ch == "P" then fg, bg = c.ok, c.bg
        else fg, bg = c.dim, c.bg end
        if x == self.cx and y == self.cy then bg = c.barbg end
        local px = ox + 2 + (x - 1) * 2
        local py = oy + 2 + (y - 1)
        nitro.put(px, py, ch, fg, bg, 1)
        nitro.put(px + 1, py, " ", fg, bg, 1)
      end
    end

    -- legenda ao lado da grade
    local lx = ox + 2 + N * 2 + 2
    nitro.put(lx, oy + 2, "# parede", c.text, c.bg, w - lx - 1)
    nitro.put(lx, oy + 3, ". corredor", c.dim, c.bg, w - lx - 1)
    nitro.put(lx, oy + 4, "P inicio", c.ok, c.bg, w - lx - 1)
    nitro.put(lx, oy + 6, "Casa: " .. self.cx .. "," .. self.cy, c.dim, c.bg, w - lx - 1)

    nitro.put(ox + 2, oy + h - 3, self.msg or "", c[self.msgCor or "dim"] or c.dim, c.bg, w - 4)
    nitro.put(ox + 2, oy + h - 2, "Setas move | # . P pinta | Del apaga | F2 salva | F3 abre", c.dim, c.bg, w - 4)
    nitro.put(ox + 2, oy + h - 1, "Esc fecha", c.dim, c.bg, w - 4)
  end,

  onKey = function(self, char, code, nitro)
    if self.grade == nil then
      self.grade = criarGrade()
      self.cx, self.cy = 2, 2
    end
    if code == 1 then return false end

    if code == 200 then self.cy = math.max(1, self.cy - 1)
    elseif code == 208 then self.cy = math.min(N, self.cy + 1)
    elseif code == 203 then self.cx = math.max(1, self.cx - 1)
    elseif code == 205 then self.cx = math.min(N, self.cx + 1)
    elseif code == 60 then salvar(self, nitro)
    elseif code == 61 then abrir(self, nitro)
    elseif code == 211 or code == 14 or char == 127 or char == 8 then
      pintar(self, ".")
    elseif char == 35 then pintar(self, "#")
    elseif char == 46 then pintar(self, ".")
    elseif char == 112 or char == 80 then pintar(self, "P")
    end
    return true
  end,

  commands = {
    -- /mapmaker validar: confere o mapa atual sem salvar (mostra o motivo se estiver errado)
    validar = function(args, nitro)
      local g = nil
      local ok, texto = pcall(nitro.readFile, ARQ)
      if ok and type(texto) == "string" then g = deTexto(texto) end
      if not g then return "nenhum mapa valido em " .. ARQ end
      local valido, info = validar(g)
      if valido then return "Mapa valido (" .. info .. " casas livres alcancaveis)" end
      return "Mapa invalido: " .. info
    end,
  },
}
