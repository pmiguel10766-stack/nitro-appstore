 -- Indice da AppStore do Nitro OS (so dados, nao executa nada).
-- Cada app: name = nome na lista, file = arquivo .lua nesta pasta, desc = descricao curta.
return {
  { name = "Contador", file = "contador.lua", desc = "App de exemplo: clique em + e -" },
  { name = "Snake", file = "snake.lua", desc = "Jogo da cobrinha", cat = "jogos", ver = "2.0", logo = true, icon_id = "snake.lua" },
  { name = "Hacker Brute-Force", file = "hack.lua", desc = "Mini-jogo de invasao de terminais e quebra de firewall.", cat = "Jogos", ver = "1.2" },
 { name = "NAS Pessoal", file = "nas_pessoal.lua", desc = "Servidor de arquivos pela Rede Local", cat = "Rede", ver = "1.1" },
 { name = "Cliente NAS", file = "cliente_nas.lua", desc = "Cliente de arquivos pela Rede Local", cat = "Rede", ver = "1.0" },
 { name = "Fuga Radiação", file = "fuga_radiacao.lua", desc = "Fuga de radiacao 2D com escudos e recorde", cat = "Jogos", ver = "1.3" },
 { name = "drive Nitro", file = "drive_nitro.lua", desc = "Armazenamento de arquivos por computador", cat = "ferramentas", ver = "1.1" },
{ name = "drive Cliente", file = "drive_cliente.lua", desc = "Baixa e envia arquivos do Drive Nitro", cat = "ferramentas", ver = "1.2" },
 { name = "NINA", file = "nina.lua", desc = "Chatbot didatico de Markov", cat = "educacao", ver = "1.4" },
  { name = "NitroSnap", file = "NitroSnap.lua", desc = "Backup de arquivos do usuario e verificacao do sistema", cat = "ferramentas", ver = "1.1" },
 { name = "GuicheControl", file = "guiche.lua", desc = "Controla a fila de senhas", cat = "ferramentas", ver = "2.4" },
 { name = "PainelSenhas", file = "painel.lua", desc = "Painel de chamadas da fila", cat = "ferramentas", ver = "2.4" },
 { name = "NitroPOS", file = "pos.lua", desc = "Caixa com carrinho, estoque e recibo", cat = "ferramentas", ver = "1.0" },
 { name = "Nitro IA", file = "groq.lua", desc = "Assistente de IA conectado via nitro.ia()", cat = "ferramentas", ver = "2.1" },
 { name = "CCDoom", file = "ccdoom.lua", desc = "Shooter 3D estilo Doom com 8 fases e modo infinito", cat = "jogo", ver = "1.0" },
 { name = "Lua Fixer", file = "lua_fixer.lua", desc = "Analisa scripts Lua com a IA local", cat = "ferramentas", ver = "1.2" },
 { name = "NetBench", file = "netbench.lua", desc = "Testa GitHub e IA local: estado, tamanho e tempo", cat = "sistema", ver = "1.0" },
 { name = "Raycaster 3D", file = "raycaster.lua", desc = "Labirinto 3D em modo raycaster", cat = "jogos", ver = "1.1" },
 { name = "Nitro MapMaker", file = "mapmaker.lua", desc = "Editor de mapas 16x16 para o Raycaster 3D", cat = "ferramentas", ver = "0.1" },
 { name = "Jornal", file = "jornal.lua", desc = "Boletim de avisos e releases", cat = "ferramentas", ver = "1.0" },
}
