-- name: Raycaster 3D
-- desc: Labirinto 3D em modo raycaster (setas ou WASD para andar e virar)
-- ver: 1.1
-- LIMITES:
-- - Nao tem laco de quadros: cada tecla anda ou vira e redesenha a cena.
-- - Desenha paredes com nitro.rect (uma coluna por chamada). Custo baixo de RAM.
-- - Sem som, sem rede, sem gravacao. Esc fecha.
-- - Le o mapa de /Download/mapas/mapa.txt. Se nao existir ou for invalido, usa o mapa padrao.
-- - Formato do mapa: linhas iguais, de 3 a 32 colunas, 3 a 32 linhas; '#' parede, '.' corredor, 'P' inicio (opcional); borda toda de '#'.
-- - Teclas: setas ou W/S (andar), A/D ou setas esquerda/direita (virar), Esc sai.

local MAPA_PADRAO = {
  "################",
  "#..............#",
  "#.####.#####...#",
  "#.#....#.......#",
  "#.#.##.#.#####.#",
  "#...#..#.#...#.#",
  "###.#.##.#.#.#.#",
  "#...#....#.#...#",
  "#.#####.##.####.#",
  "#.....#.....#..#",
  "#.###.#####.#.#.#",
  "#...#.....#.#...#",
  "###.#####.#.###.#",
  "#...........#...#",
  "#.#########.#...#",
  "################",
}
local MAPA_ARQ = "/Download/mapas/mapa.txt"
local MAP = MAPA_PADRAO
local MAP_H = #MAP
local MAP_W = #MAP[1]

local STEP = 0.35          -- passo por tecla
local TURN = 0.25          -- giro por tecla (radianos)
local MAX_DIST = 20
-- cores de parede da mais perto (1) a mais longe (5)
local PAREDE = { 0xE8E8E8, 0xB8B8B8, 0x888888, 0x5A5A5A, 0x2E2E2E }
local TETO, CHAO = 0x1A1A2E, 0x3A2E1E

-- Valida um mapa lido do arquivo. Devolve as linhas e a posicao inicial, ou nil e o motivo.
local function validarMapa(texto)
  local rows = {}
  for linha in (texto .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    if linha ~= "" then table.insert(rows, linha) end
  end
  if #rows < 3 or #rows > 32 then return nil, "altura invalida" end
  local w = #rows[1]
  if w < 3 or w > 32 then return nil, "largura invalida" end
  local inicio = nil
  for y, l in ipairs(rows) do
    if #l ~= w then return nil, "linhas de tamanhos diferentes" end
    if l:find("[^#%.P]") then return nil, "caractere invalido" end
    local px = l:find("P", 1, true)
    if px and not inicio then inicio = { x = px - 0.5, y = y - 0.5 } end
  end
  for x = 1, w do
    if rows[1]:sub(x, x) ~= "#" or rows[#rows]:sub(x, x) ~= "#" then return nil, "borda aberta" end
  end
  for y = 1, #rows do
    if rows[y]:sub(1, 1) ~= "#" or rows[y]:sub(w, w) ~= "#" then return nil, "borda aberta" end
  end
  return rows, inicio
end

-- Primeira casa livre do mapa (usada quando o arquivo nao marca o 'P')
local function primeiraCasa(rows)
  for y, l in ipairs(rows) do
    local x = l:find(".", 1, true)
    if x then return { x = x - 0.5, y = y - 0.5 } end
  end
  return nil
end

-- Carrega /Download/mapas/mapa.txt; se falhar, volta para o mapa padrao
local function carregarMapa(self, nitro)
  self.origem = "padrao"
  self.inicio = nil
  MAP, MAP_H, MAP_W = MAPA_PADRAO, #MAPA_PADRAO, #MAPA_PADRAO[1]
  if type(nitro) ~= "table" or type(nitro.readFile) ~= "function" then return end
  local okL, texto = pcall(nitro.readFile, MAPA_ARQ)
  if not okL or type(texto) ~= "string" then return end
  local rows, inicio = validarMapa(texto)
  if not rows then
    self.msg, self.msgCor = "Mapa invalido: " .. tostring(inicio) .. ". Usando o padrao.", "warn"
    return
  end
  MAP, MAP_H, MAP_W = rows, #rows, #rows[1]
  self.inicio = inicio or primeiraCasa(rows)
  self.origem = "mapa.txt"
end

local function ehParede(x, y)
  if x < 0 or y < 0 or x >= MAP_W or y >= MAP_H then return true end
  return MAP[y + 1]:sub(x + 1, x + 1) == "#"
end

-- Estado inicial: jogador no canto livre, olhando para a direita
local function iniciar(self, nitro)
  carregarMapa(self, nitro)
  if self.inicio then
    self.px, self.py = self.inicio.x, self.inicio.y
  else
    self.px, self.py = 1.5, 1.5
  end
  self.dx, self.dy = 1.0, 0.0
  self.plx, self.ply = 0.0, 0.66      -- plano da camera (define o campo de visao)
  if not self.msg then
    self.msg = "Setas ou WASD. Esc sai."
    self.msgCor = "dim"
  end
end

local function andar(self, sentido)
  local nx = self.px + self.dx * STEP * sentido
  local ny = self.py + self.dy * STEP * sentido
  -- so anda se a nova posicao nao bater numa parede
  if not ehParede(math.floor(nx), math.floor(self.py)) then self.px = nx end
  if not ehParede(math.floor(self.px), math.floor(ny)) then self.py = ny end
end

local function virar(self, angulo)
  local c, s = math.cos(angulo), math.sin(angulo)
  local odx, ody = self.dx, self.dy
  self.dx = odx * c - ody * s
  self.dy = odx * s + ody * c
  local opx, opy = self.plx, self.ply
  self.plx = opx * c - opy * s
  self.ply = opx * s + opy * c
end

-- Lanca um raio por coluna (DDA) e devolve a distancia da parede e o lado atingido
local function raio(self, camX)
  local rdx = self.dx + self.plx * camX
  local rdy = self.dy + self.ply * camX
  local mapX, mapY = math.floor(self.px), math.floor(self.py)
  local ddx = (rdx == 0) and 1e30 or math.abs(1 / rdx)
  local ddy = (rdy == 0) and 1e30 or math.abs(1 / rdy)
  local stepX, stepY, sdx, sdy
  if rdx < 0 then stepX = -1; sdx = (self.px - mapX) * ddx else stepX = 1; sdx = (mapX + 1 - self.px) * ddx end
  if rdy < 0 then stepY = -1; sdy = (self.py - mapY) * ddy else stepY = 1; sdy = (mapY + 1 - self.py) * ddy end

  local lado, dist = 0, 0
  for _ = 1, MAX_DIST * 4 do
    if sdx < sdy then
      sdx = sdx + ddx; mapX = mapX + stepX; lado = 0
    else
      sdy = sdy + ddy; mapY = mapY + stepY; lado = 1
    end
    if ehParede(mapX, mapY) then
      if lado == 0 then
        dist = (mapX - self.px + (1 - stepX) / 2) / rdx
      else
        dist = (mapY - self.py + (1 - stepY) / 2) / rdy
      end
      break
    end
  end
  if dist <= 0 then dist = MAX_DIST end
  return dist, lado
end

-- Desenha a cena dentro da janela: teto, chao e uma coluna por raio
local function desenhar(self, nitro)
  local c = nitro.colors
  local w, h = self.w, self.h
  local ox, oy = self.x, self.y
  local vw, vh = w - 2, h - 4      -- area de visao (sobra 3 linhas para o HUD)

  nitro.rect(ox, oy, w, h, c.bg)
  nitro.rect(ox + 1, oy + 1, vw, math.floor(vh / 2), TETO)
  nitro.rect(ox + 1, oy + 1 + math.floor(vh / 2), vw, vh - math.floor(vh / 2), CHAO)

  for col = 0, vw - 1 do
    local camX = 2 * col / vw - 1
    local dist, lado = raio(self, camX)
    local altura = math.floor(vh / dist)
    local topo = math.floor((vh - altura) / 2)
    if topo < 0 then topo = 0 end
    local fim = topo + altura
    if fim > vh - 1 then fim = vh - 1 end
    local faixa = math.floor(dist * 1.3) + 1
    if faixa > 5 then faixa = 5 end
    local cor = PAREDE[faixa]
    if lado == 1 and faixa < 5 then cor = PAREDE[faixa + 1] end
    nitro.rect(ox + 1 + col, oy + 1 + topo, 1, fim - topo + 1, cor)
  end

  -- HUD: posicao e controles
  nitro.put(ox + 2, oy + h - 3, string.format("Pos %.1f, %.1f  Mapa: %s", self.px, self.py, self.origem or "padrao"), c.dim, c.bg, w - 4)
  nitro.put(ox + 2, oy + h - 2, self.msg or "", c[self.msgCor or "dim"] or c.dim, c.bg, w - 4)
  nitro.put(ox + 2, oy + h - 1, "W/S anda | A/D vira | Esc sai", c.dim, c.bg, w - 4)
end

return {
  title = "Raycaster 3D",
  w = 60,
  h = 22,

  body = function(self, nitro)
    if self.px == nil then iniciar(self, nitro) end
    if type(nitro) ~= "table" or type(nitro.colors) ~= "table" then return end
    desenhar(self, nitro)
  end,

  onKey = function(self, char, code, nitro)
    if self.px == nil then iniciar(self, nitro) end
    if code == 1 then return false end

    -- andar: seta cima ou W
    if code == 200 or char == 119 or char == 87 then
      andar(self, 1)
      self.msg, self.msgCor = "", "dim"
    -- recuar: seta baixo ou S
    elseif code == 208 or char == 115 or char == 83 then
      andar(self, -1)
      self.msg, self.msgCor = "", "dim"
    -- virar a esquerda: seta esquerda ou A
    elseif code == 203 or char == 97 or char == 65 then
      virar(self, -TURN)
    -- virar a direita: seta direita ou D
    elseif code == 205 or char == 100 or char == 68 then
      virar(self, TURN)
    else
      return true
    end
    return true
  end,
}

