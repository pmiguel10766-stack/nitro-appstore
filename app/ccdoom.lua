-- name: CCDoom
-- desc: Shooter 3D estilo Doom (port do CCDoom para o Nitro OS)

--[[
CCDoom para o Nitro OS
Port do CCDoom (ComputerCraft, por Xella, licenca MIT) para o formato de app
do Nitro OS. O cenario e desenhado por raycasting com nitro.rect / nitro.put.

Controles
  W A S D        andar
  Setas          esquerda/direita giram, cima/baixo olham
  Espaco         atirar
  Q              virar 180 graus
  Ctrl esq.      reiniciar a fase
  Esc            voltar ao menu

Premissas sobre a API do Nitro (confirme na primeira execucao)
  - body(self, nitro) e chamado a cada quadro (live = true).
  - onKey recebe o evento do teclado no formato do OpenComputers
    (key_down / key_up, endereco, caractere, codigo). O codigo da tecla e
    o ultimo numero dos argumentos.
  - O tempo de jogo usa DT fixo por quadro (os.clock nao existe no sandbox).
  - As coordenadas de nitro.rect / nitro.put sao de tela; somamos self.x/self.y.
]]

local app = {}
app.title = "CCDoom"
app.w = 80
app.h = 26
app.live = true

---------------------------------------------------------------- constantes
local DT = 0.1               -- segundos por quadro
local MAX_HP = 5
local FOV_K = 1.0            -- tan(45 graus): campo de visao de 90 graus
local PLAYER_SPEED = 3       -- unidades por segundo (mesmo valor do original)
local TURN_SPEED = 100       -- graus por segundo
local LOOK_LIMIT = 80        -- graus de olhar para cima/baixo
local ENEMY2_SPEED = 2.5
local ENEMY_COOLDOWN = 30    -- 3 segundos
local SHOOT_TICKS = 4
local HURT_TICKS = 3
local KEY_HOLD = 5           -- quadros que uma tecla continua "pressionada"
local HUD_ROWS = 2
local RAY_W = 2              -- largura de cada raio em caracteres
local LAST_LEVEL = 8
local MENU = { "Jogar (fases 1 a 8)", "Modo infinito", "Recordes" }

local K = {
  ESC = 1, BACK = 14, ENTER = 28, LCTRL = 29, Q = 16,
  W = 17, A = 30, S = 31, D = 32, SPACE = 57,
  UP = 200, LEFT = 203, RIGHT = 205, DOWN = 208,
}

local C = {
  white = 0xFFFFFF, dim = 0x9A9A9A, red = 0xFF2D2D, yellow = 0xFFD21F,
  black = 0x000000, bg = 0x0A0A0A, hud = 0x111111,
  ceil = 0x2A2A33, floor = 0x4A3B2E,
  wallZ = 0xB5651D, wallX = 0x8E3F2A, wallXZ = 0x6F8FA8,
  doorX = 0x2F8F3A, doorZ = 0xB0231F,
  e1 = 0xD9B115, e2 = 0x4CAF50, pillar = 0x3FC7C7, corpse = 0x6E1010,
  gunBody = 0x2B2B2B, gunBarrel = 0x606060, flash = 0xFFD21F, hurt = 0x8A0000,
  okGreen = 0x3DDC84,
}

local WALL_COLOR = { [1] = C.wallZ, [2] = C.wallX, [3] = C.wallXZ, [4] = C.doorX, [5] = C.doorZ }

-- Tipos de celula. 1-3 paredes, 4 porta X (verde), 5 porta Z (vermelha),
-- 6 pilar solido (esmeralda do original). 0 = chao.
local CELL = { ["1"] = 1, ["2"] = 2, ["3"] = 3, ["d"] = 4, ["e"] = 5, ["6"] = 6 }

local LEVELS = {
  [1] = {
    "",
    "      32222223",
    "      1      e",
    "      1      e",
    "      1      1",
    "      1      1",
    "      10     1",
    "      32222223"
  },
  [2] = {
    "",
    "             3223",
    "             e0 1",
    "             e  1",
    "             1  1",
    "             1  1",
    "             1  1",
    "             1  1",
    "             14 1",
    "             1  1",
    "             3dd3"
  },
  [3] = {
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "        322223",
    "        1   51",
    "        1    1",
    "        1  223dd322223",
    "        1     0      1",
    "        1            e",
    "        1            e",
    "        1 5      4   1",
    "        32222222222223"
  },
  [4] = {
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "                     322dd23",
    "                     1     1",
    "                     e    51",
    "                     e0    1",
    "                     3222223"
  },
  [5] = {
    "",
    "                322223",
    "                1 5  1",
    "                1  5 1",
    "                1    1",
    "                1    1",
    "                1  223222223",
    "                1    5     e",
    "                1 4        e",
    "                1        0 1",
    "                32222222dd23"
  },
  [6] = {
    "",
    "                     32dd222222223",
    "                     1   4       1",
    "                     1           1",
    "                     1  4        1",
    "                     1           1",
    "                     3222223   5 1",
    "                           e     1",
    "                           e0    1",
    "                           1     1",
    "                           3222223"
  },
  [7] = {
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "                                32222222223",
    "                                e  5      1",
    "                                e 5    0  1",
    "                                322222dd223"
  },
  [8] = {
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "                            32222222dd3",
    "                            1 5  4   41",
    "                            1         1",
    "                            1   3222223",
    "                            1   e",
    "                            1  0e",
    "                            32223"
  }
}

---------------------------------------------------------------- estado
local N                                   -- API nitro (definida no primeiro quadro)
local V = { x = 1, y = 1, w = 80, h = 26 } -- area da janela
local S = { mode = "menu", sel = 1, best = 0, bestEndless = 0, frame = 0 }
local inited = false
local keyLast = {}

local grid, enemies, pillars = {}, {}, {}
local level = 1
local endless = false
local levelCount = 0
local px, pz, ang, pitch = 0, 0, 0, 0
local hp, score, time = MAX_HP, 0, 0
local cool, flash, hurt, bob = 0, 0, 0, 0

---------------------------------------------------------------- utilitarios
local function slen(s)
  local _, n = s:gsub("[^\128-\191]", "")
  return n
end

local function centerX(s)
  return math.floor((V.w - slen(s)) / 2)
end

local function rect(x, y, w, h, c)
  if w > 0 and h > 0 then
    N.rect(V.x + x, V.y + y, w, h, c)
  end
end

local function put(x, y, s, fg, bg)
  N.put(V.x + x, V.y + y, s, fg or C.white, bg or C.bg)
end

-- Escurece uma cor 0xRRGGBB pelo fator f (0..1). Sem operadores bit a bit (Lua 5.2).
local function shade(base, f)
  if f < 0.15 then f = 0.15 end
  if f > 1 then f = 1 end
  local r = math.floor(base / 65536) % 256
  local g = math.floor(base / 256) % 256
  local b = base % 256
  return math.floor(r * f) * 65536 + math.floor(g * f) * 256 + math.floor(b * f)
end

local function clock(t)
  local s = math.floor(t)
  return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

local function isDown(code)
  return (S.frame - (keyLast[code] or -1000)) <= KEY_HOLD
end

---------------------------------------------------------------- recordes
local function saveRecords()
  if N then
    pcall(function()
      N.cfg.save("ccdoom", { best = S.best, bestEndless = S.bestEndless })
    end)
  end
end

local function loadRecords()
  local ok, data = pcall(function() return N.cfg.load("ccdoom") end)
  if ok and type(data) == "table" then
    S.best = tonumber(data.best) or 0
    S.bestEndless = tonumber(data.bestEndless) or 0
  end
end

---------------------------------------------------------------- mapa
local function cellAt(x, z)
  local row = grid[math.floor(z + 0.5)]
  return row and row[math.floor(x + 0.5)] or 3   -- fora do mapa = parede
end

-- Posicao livre para o jogador/inimigos: portas nao bloqueiam (o original tambem nao).
local function free(x, z)
  local c = cellAt(x, z)
  return c == 0 or c == 4 or c == 5
end

-- Linha de visao usada pelos inimigos atiradores (mesma logica do original).
local function clearLine(x1, z1, x2, z2)
  local dx, dz = x2 - x1, z2 - z1
  local dist = math.sqrt(dx * dx + dz * dz)
  local n = math.floor(dist / 0.15)
  for i = 1, n do
    local t = (i * 0.15) / dist
    if not free(x1 + dx * t, z1 + dz * t) then
      return false
    end
  end
  return true
end

local function loadLevel(n)
  level = n
  grid, enemies, pillars = {}, {}, {}
  local rows = LEVELS[n]
  for z = 1, #rows do
    grid[z] = {}
    local row = rows[z]
    for x = 1, #row do
      local ch = row:sub(x, x)
      local code = CELL[ch] or 0
      if ch == "0" then
        px, pz = x, z
      elseif ch == "4" then
        enemies[#enemies + 1] = { x = x, z = z, kind = 1, alive = true, cd = ENEMY_COOLDOWN }
      elseif ch == "5" then
        enemies[#enemies + 1] = { x = x, z = z, kind = 2, alive = true, cd = 0 }
      elseif code == 6 then
        pillars[#pillars + 1] = { x = x, z = z }
      end
      grid[z][x] = code
    end
  end
end

---------------------------------------------------------------- raycasting
-- Lança um raio a partir de (ox, oz) em coordenadas "deslocadas" (+0.5),
-- onde a celula de indice i ocupa [i, i+1). Devolve distancia perpendicular,
-- tipo da celula atingida e lado (0 = eixo X, 1 = eixo Z).
local function castRay(ox, oz, rx, rz)
  if rx == 0 then rx = 1e-9 end
  if rz == 0 then rz = 1e-9 end
  local mx, mz = math.floor(ox), math.floor(oz)
  local ddx, ddz = math.abs(1 / rx), math.abs(1 / rz)
  local stepX, stepZ, sdx, sdz
  if rx < 0 then
    stepX = -1; sdx = (ox - mx) * ddx
  else
    stepX = 1; sdx = (mx + 1 - ox) * ddx
  end
  if rz < 0 then
    stepZ = -1; sdz = (oz - mz) * ddz
  else
    stepZ = 1; sdz = (mz + 1 - oz) * ddz
  end
  local side, code = 0, 0
  for _ = 1, 120 do
    if sdx < sdz then
      sdx = sdx + ddx; mx = mx + stepX; side = 0
    else
      sdz = sdz + ddz; mz = mz + stepZ; side = 1
    end
    local row = grid[mz]
    code = row and row[mx] or 3
    if code >= 1 and code <= 5 then break end
  end
  if code == 0 then code = 3 end
  local perp
  if side == 0 then
    perp = (mx - ox + (1 - stepX) / 2) / rx
  else
    perp = (mz - oz + (1 - stepZ) / 2) / rz
  end
  return perp, code, side
end

---------------------------------------------------------------- jogo
local function hurtPlayer()
  hp = hp - 1
  hurt = HURT_TICKS
end

local function shoot()
  local rad = math.rad(ang)
  local dx, dz = math.cos(rad), math.sin(rad)

  -- distancia ate a primeira parede/pilar no centro da tela
  local wall = 10
  local t = 0
  while t < 10 do
    t = t + 0.15
    if not free(px + dx * t, pz + dz * t) then
      wall = t
      break
    end
  end

  local best, bestD = nil, wall
  for _, e in ipairs(enemies) do
    if e.alive then
      local ex, ez = e.x - px, e.z - pz
      local along = ex * dx + ez * dz
      local across = math.abs(ex * dz - ez * dx)
      if along > 0 and along < bestD and across < 0.5 then
        best, bestD = e, along
      end
    end
  end
  if best then
    best.alive = false
    score = score + 10
  end
end

local function updateEnemies()
  for _, e in ipairs(enemies) do
    if e.alive then
      e.cd = e.cd - 1
      if e.kind == 1 then
        if e.cd <= 0 and clearLine(e.x, e.z, px, pz) then
          hurtPlayer()
          e.cd = ENEMY_COOLDOWN
        end
      else
        local dx, dz = px - e.x, pz - e.z
        local d = math.sqrt(dx * dx + dz * dz)
        if d >= 0.5 then
          local step = ENEMY2_SPEED * DT
          local nx, nz = e.x + dx / d * step, e.z + dz / d * step
          if free(nx, e.z) then e.x = nx end
          if free(e.x, nz) then e.z = nz end
        end
        if e.cd <= 0 and d < 1 then
          hurtPlayer()
          e.cd = ENEMY_COOLDOWN
        end
      end
    end
  end
end

local function updatePlayer()
  local rad = math.rad(ang)
  local dx, dz = math.cos(rad), math.sin(rad)
  local mx, mz = 0, 0
  if isDown(K.W) then mx, mz = mx + dx, mz + dz end
  if isDown(K.S) then mx, mz = mx - dx, mz - dz end
  if isDown(K.A) then mx, mz = mx + dz, mz - dx end
  if isDown(K.D) then mx, mz = mx - dz, mz + dx end

  local len = math.sqrt(mx * mx + mz * mz)
  if len > 0 then
    local k = PLAYER_SPEED * DT / len
    local nx, nz = px + mx * k, pz + mz * k
    if free(nx, pz) then px = nx end
    if free(px, nz) then pz = nz end
    bob = bob + DT * 9
  else
    bob = bob * 0.8
  end

  if isDown(K.LEFT) then ang = ang - TURN_SPEED * DT end
  if isDown(K.RIGHT) then ang = ang + TURN_SPEED * DT end
  if isDown(K.UP) then pitch = math.min(LOOK_LIMIT, pitch + TURN_SPEED * DT) end
  if isDown(K.DOWN) then pitch = math.max(-LOOK_LIMIT, pitch - TURN_SPEED * DT) end
end

local function finish(mode)
  if mode == "win" then
    score = score + hp * 16 + 400 - 8 * math.min(50, math.floor(time))
  end
  if endless then
    S.bestEndless = math.max(S.bestEndless, score)
  else
    S.best = math.max(S.best, score)
  end
  saveRecords()
  S.mode = mode
end

local function checkDoor()
  local c = cellAt(px, pz)
  if c == 4 or c == 5 then
    if endless then
      levelCount = levelCount + 1
      local nxt = level
      while nxt == level do
        nxt = math.random(1, LAST_LEVEL)
      end
      loadLevel(nxt)
    elseif level < LAST_LEVEL then
      loadLevel(level + 1)
    else
      finish("win")
    end
  end
end

local function updateGame()
  time = time + DT
  cool = math.max(0, cool - 1)
  flash = math.max(0, flash - 1)
  hurt = math.max(0, hurt - 1)

  if isDown(K.SPACE) and cool <= 0 then
    shoot()
    cool = SHOOT_TICKS
    flash = SHOOT_TICKS
  end

  updatePlayer()
  updateEnemies()
  checkDoor()
  if hp <= 0 and S.mode == "game" then
    finish("dead")
  end
end

local function startGame(isEndless)
  endless = isEndless
  hp, score, time, levelCount = MAX_HP, 0, 0, 0
  cool, flash, hurt = 0, 0, 0
  pitch = 0
  ang = 0
  loadLevel(endless and math.random(1, LAST_LEVEL) or 1)
  S.mode = "game"
end

---------------------------------------------------------------- desenho
local function drawGame()
  local VW = V.w
  local VH = V.h - HUD_ROWS
  local rays = math.floor(VW / RAY_W)
  local rad = math.rad(ang)
  local dirX, dirZ = math.cos(rad), math.sin(rad)
  local planeX, planeZ = -dirZ * FOV_K, dirX * FOV_K
  local vscale = VW / 4                       -- linhas por unidade a 1 de distancia
  local horizon = math.floor(VH / 2 - pitch / LOOK_LIMIT * VH * 0.35 + 0.5)
  if horizon < 0 then horizon = 0 end
  if horizon > VH then horizon = VH end

  -- teto e chao
  rect(0, 0, VW, horizon, C.ceil)
  rect(0, horizon, VW, VH - horizon, C.floor)

  -- paredes
  local zbuf = {}
  for c = 0, rays - 1 do
    local camX = 2 * (c + 0.5) / rays - 1
    local rx = dirX + planeX * camX
    local rz = dirZ + planeZ * camX
    local perp, code, side = castRay(px + 0.5, pz + 0.5, rx, rz)
    zbuf[c] = perp
    local lineH = math.floor(vscale / perp + 0.5)
    local top = horizon - math.floor(lineH / 2)
    local bot = top + lineH - 1
    if top < 0 then top = 0 end
    if bot > VH - 1 then bot = VH - 1 end
    if bot >= top then
      local f = 1 - perp / 18
      if side == 1 then f = f * 0.72 end
      rect(c * RAY_W, top, RAY_W, bot - top + 1, shade(WALL_COLOR[code] or C.wallZ, f))
    end
  end

  -- sprites (inimigos, cadaveres e pilares), do mais longe para o mais perto
  local sprites = {}
  for _, p in ipairs(pillars) do
    sprites[#sprites + 1] = { x = p.x, z = p.z, col = C.pillar, hgt = 1.0, wid = 0.5 }
  end
  for _, e in ipairs(enemies) do
    if e.alive then
      sprites[#sprites + 1] = {
        x = e.x, z = e.z, hgt = 1.0, wid = 0.6,
        col = (e.kind == 1) and C.e1 or C.e2,
      }
    else
      sprites[#sprites + 1] = { x = e.x, z = e.z, col = C.corpse, hgt = 0.2, wid = 0.8 }
    end
  end
  local det = FOV_K   -- determinante da base (dir, plano)
  for _, s in ipairs(sprites) do
    local sx, sz = s.x - px, s.z - pz
    s.depth = (planeZ * sx - planeX * sz) / det
    s.lat = (dirX * sz - dirZ * sx) / det
  end
  table.sort(sprites, function(a, b) return a.depth > b.depth end)

  for _, s in ipairs(sprites) do
    if s.depth > 0.2 then
      local scale = vscale / s.depth
      local cx = (s.lat / s.depth + 1) * VW / 2
      local half = scale * s.wid            -- meia largura em caracteres (2 * scale * wid / 2)
      local hgt = scale * s.hgt
      local bottom = horizon + 0.5 * scale  -- base no chao (camera a 0.5)
      local top = bottom - hgt
      local c0 = math.max(0, math.floor((cx - half) / RAY_W))
      local c1 = math.min(rays - 1, math.floor((cx + half) / RAY_W))
      local t = math.max(0, math.floor(top + 0.5))
      local b = math.min(VH - 1, math.floor(bottom + 0.5) - 1)
      local col = shade(s.col, 1 - s.depth / 18)
      if b >= t then
        for c = c0, c1 do
          if zbuf[c] > s.depth then
            rect(c * RAY_W, t, RAY_W, b - t + 1, col)
          end
        end
      end
    end
  end

  -- borda vermelha quando o jogador leva dano
  if hurt > 0 then
    rect(0, 0, VW, 1, C.hurt)
    rect(0, VH - 1, VW, 1, C.hurt)
    rect(0, 0, 2, VH, C.hurt)
    rect(VW - 2, 0, 2, VH, C.hurt)
  end

  -- arma com balanco ao andar
  local gx = math.floor(VW / 2) - 4 + math.floor(math.sin(bob) * 1.5 + 0.5)
  local gy = VH - 4 + math.floor(math.abs(math.sin(bob)) * 1.5)
  if flash > 0 then rect(gx + 2, gy - 1, 3, 1, C.flash) end
  rect(gx + 2, gy, 3, 2, C.gunBarrel)
  rect(gx, gy + 2, 7, 2, C.gunBody)

  -- HUD
  rect(0, VH, VW, HUD_ROWS, C.hud)
  local h = math.max(0, hp)
  local bar = string.rep("#", h) .. string.rep("-", MAX_HP - h)
  local fase = endless and ("INFINITO " .. (levelCount + 1)) or ("FASE " .. level .. "/" .. LAST_LEVEL)
  put(1, VH, "VIDA [" .. bar .. "]  PONTOS " .. score .. "  TEMPO " .. clock(time) .. "  " .. fase,
    h <= 1 and C.red or C.white, C.hud)
  put(1, VH + 1, "WASD andar  Setas girar/olhar  Espaco atirar  Q virar  Esc menu",
    C.dim, C.hud)
end

local function drawMenu()
  rect(0, 0, V.w, V.h, C.bg)
  local title = "C C D O O M"
  put(centerX(title), 4, title, C.red, C.bg)
  local sub = "Shooter 3D para o Nitro OS"
  put(centerX(sub), 6, sub, C.dim, C.bg)
  for i, opt in ipairs(MENU) do
    local y = 10 + (i - 1) * 2
    local label = (i == S.sel and "> " or "  ") .. opt
    if i == S.sel then
      rect(centerX(label) - 1, y, slen(label) + 2, 1, C.red)
      put(centerX(label), y, label, C.black, C.red)
    else
      put(centerX(label), y, label, C.white, C.bg)
    end
  end
  local hint = "Setas/W S escolhem, Enter abre"
  put(centerX(hint), V.h - 2, hint, C.dim, C.bg)
end

local function drawScores()
  rect(0, 0, V.w, V.h, C.bg)
  local title = "RECORDES"
  put(centerX(title), 4, title, C.yellow, C.bg)
  local l1 = "Melhor pontuacao (fases): " .. S.best
  local l2 = "Melhor pontuacao (infinito): " .. S.bestEndless
  put(centerX(l1), 9, l1, C.white, C.bg)
  put(centerX(l2), 11, l2, C.white, C.bg)
  local hint = "Enter ou Esc: voltar"
  put(centerX(hint), V.h - 2, hint, C.dim, C.bg)
end

local function drawEnd()
  local won = (S.mode == "win")
  local bg = won and 0x102A10 or 0x2A0808
  rect(0, 0, V.w, V.h, bg)
  local t1 = won and "VOCE VENCEU!" or "VOCE MORREU"
  put(centerX(t1), 8, t1, won and C.okGreen or C.red, bg)
  local t2 = "Pontuacao: " .. score
  put(centerX(t2), 10, t2, C.white, bg)
  local t3 = endless and ("Fases vencidas: " .. levelCount) or ("Fase: " .. level .. "/" .. LAST_LEVEL)
  put(centerX(t3), 12, t3, C.white, bg)
  local hint = "Enter: voltar ao menu"
  put(centerX(hint), 15, hint, C.yellow, bg)
end

---------------------------------------------------------------- entrada e janela
local function menuKey(code)
  if code == K.UP or code == K.W then
    S.sel = math.max(1, S.sel - 1)
  elseif code == K.DOWN or code == K.S then
    S.sel = math.min(#MENU, S.sel + 1)
  elseif code == K.ENTER or code == K.SPACE then
    if S.sel == 1 then
      startGame(false)
    elseif S.sel == 2 then
      startGame(true)
    else
      S.mode = "scores"
    end
  end
end

-- Aceita os argumentos do evento do OpenComputers, com ou sem o nome do evento.
app.onKey = function(self, nitro, ...)
  if type(nitro) == "table" then N = nitro end
  local args = { ... }
  local kind, code = nil, nil
  if type(args[1]) == "string" and (args[1] == "key_down" or args[1] == "key_up") then
    kind = args[1]
  end
  for i = #args, 1, -1 do
    if type(args[i]) == "number" then
      code = args[i]
      break
    end
  end
  if not code then return end

  if kind == "key_up" then
    keyLast[code] = -1000
    return
  end
  keyLast[code] = S.frame

  local m = S.mode
  if m == "menu" then
    menuKey(code)
  elseif m == "game" then
    if code == K.Q then
      ang = ang + 180
    elseif code == K.ESC then
      S.mode = "menu"
    elseif code == K.LCTRL then
      startGame(endless)
    end
  elseif m == "scores" then
    if code == K.ENTER or code == K.ESC or code == K.BACK or code == K.SPACE then
      S.mode = "menu"
    end
  else -- dead / win
    if code == K.ENTER or code == K.ESC or code == K.SPACE then
      S.mode = "menu"
    end
  end
end

app.body = function(self, nitro)
  N = nitro
  V.x, V.y = self.x, self.y
  V.w = self.w or app.w
  V.h = self.h or app.h
  if not inited then
    inited = true
    loadRecords()
  end
  S.frame = S.frame + 1

  if S.mode == "game" then
    updateGame()
  end

  if S.mode == "game" then
    drawGame()
  elseif S.mode == "menu" then
    drawMenu()
  elseif S.mode == "scores" then
    drawScores()
  else
    drawEnd()
  end
end

return app
