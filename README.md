# VIctory Poor's Edition 🪙

**A VIctory dos pobres.** Uma versão do [VIctory](https://github.com/Marvisak/VIctory) (a camada que roda o dump de
**Xbox Series do GTA VI** no Windows) ajustada para PC fraco: **placa de 8 GB, 16 GB de RAM, processador de 6 núcleos**.
Feita e testada jogando, partida por partida, num PC com **RX 6600**. O "Robin Hood das placas de vídeo".

> **Este repositório não tem nenhum arquivo do jogo.** Você precisa do **seu próprio dump**, obtido legalmente. Não tem
> relação com a Rockstar/Take-Two, com a AMD nem com a NVIDIA. Veja [docs/asset-policy.md](docs/asset-policy.md).
>
> **Versão experimental.** Roda o prólogo e o mundo aberto, mas ainda tem problemas (lista abaixo). Não espere um port
> oficial.

English summary at the end.

---

## O PC em que foi feito e testado

| Peça | O que é |
|---|---|
| Placa de vídeo | **AMD Radeon RX 6600 8 GB** (RDNA2), driver Adrenalin 32.0.21045, PCIe 3.0 x8, sem Resizable BAR |
| Processador | **AMD Ryzen 5 5600G** (6 núcleos / 12 threads) |
| RAM | **16 GB DDR4**, rodando a **2400 MHz** (placa-mãe A320, não sobe) |
| Disco | SSD NVMe; arquivo de paginação automático (~24 GB) |
| Sistema | **Windows 10 22H2** (19045) |
| Jogo | dump de Xbox Series v1.0.2.1, perfil **Series S** |

Só foi testado nesse PC. Em outro, os números mudam.

## O que dá para esperar (medido nesse PC)

| | VIctory-NVIDIA (base) neste PC | **Poor's Edition** |
|---|---|---|
| Fantasma / rastros / quadrados pretos ao girar a câmera | sim (FSR4 traduzido do jogo) | **não** (o FSR de PC da AMD) |
| Imagem | 720p, borrada | **saída 1080p** (3D em 1280×720 + FSR), HUD nítido |
| Modelos esticando pela tela | sim | **corrigido** |
| fps na rua / de carro | 6–9 | **8–15** (depende para onde olha: o lado da cidade pesa mais) |
| fps em lugar fechado | 10–13 | **15–20** |
| Travadas ao carregar (> 250 ms) | ~6 por minuto | **~1,5 por minuto** |
| Prólogo inteiro + mundo aberto | caía no mundo aberto | **roda** (sessões de 20–40 min) |

**Por que não passa disso:** o fps é limitado pelo **processador**: a camada traduz cada comando de vídeo do console, e o
custo cresce com o número de objetos na tela (2 mil → ~17 fps, 11 mil → ~7 fps). A placa fica bem folgada. Com 32 GB de RAM
e um processador mais novo, o teto sobe.

## Quem pode usar

- **Windows 10 ou 11, 64 bits.**
- **Placa DirectX 12 Ultimate** (Shader Model 6.6 + mesh shaders):
  - **AMD RX 6000 (RDNA2) ou mais nova** (RX 6600, 6700, 7600, 7800, 9070...): é o público principal desta versão.
  - NVIDIA RTX 20 ou mais nova: deve funcionar (a base é de NVIDIA), mas aqui não foi testado; quem tem RTX tem DLSS na
    [VIctory-NVIDIA](https://github.com/trustno1-coder/VIctory-NVIDIA).
  - Intel Arc: não testado.
  - **Não roda**: RX 5000 (RDNA1), RX 500/400, GTX 10/16 (sem mesh shaders).
- **8 GB de placa no mínimo.** Com 12–16 GB o maior problema daqui (a placa enchendo) praticamente some.
- **16 GB de RAM no mínimo; 32 GB recomendado** (com 16 GB o Windows usa o disco quando a cidade carrega).
- Processador de **6 núcleos / 12 threads** ou melhor.

## Como instalar e jogar

### Jeito fácil (sem compilar)

1. Em **[Releases](../../releases)** (à direita na página do GitHub), baixe o **`VIctory-Poors-Edition-...-windows.zip`**.
2. **Antes de extrair**: botão direito no ZIP → **Propriedades** → marque **"Desbloquear"** → OK. Extraia numa pasta **sem
   acentos**, por exemplo `C:\Jogos\VIctory-Poors`.
3. Dê dois cliques em **`Jogar-VIctory-Poors.cmd`**. Na primeira vez abre uma janela: **escolha o `Game.exe`** (ou
   `game_scarlett_master.exe`) do **seu** dump. Ele baixa sozinho o Direct3D 12 novo da Microsoft e o FSR da AMD.
4. Se aparecer erro de **`VCRUNTIME140.dll`**, instale o
   [Visual C++ Redistributable x64 da Microsoft](https://aka.ms/vs/17/release/vc_redist.x64.exe) e abra de novo.
5. Se o Windows mostrar "O Windows protegeu o computador", clique em **Mais informações → Executar assim mesmo** (é o nosso
   `.cmd`; o código está todo aqui no repositório).

O resto (controle, primeira partida, save) está nos passos de baixo, a partir do 4.

### Compilando você mesmo

1. Instale o [Rust](https://rustup.rs) (o instalador padrão, `rustup-init.exe`, opção 1) e as
   [Ferramentas de Build do Visual Studio](https://visualstudio.microsoft.com/visual-cpp-build-tools/) marcando
   **"Desenvolvimento para desktop com C++"**. Reinicie o PC depois.
2. Baixe este repositório (botão verde **Code → Download ZIP**). **Antes de extrair**: clique com o botão direito no ZIP →
   **Propriedades → marque "Desbloquear" → OK** (senão o Windows reclama dos scripts). Extraia numa pasta **sem acentos e sem
   espaços**, por exemplo `C:\Jogos\VIctory-Poors`.
3. Abra essa pasta no Explorador, clique na barra de endereço, digite `cmd` e aperte Enter. Na janela preta, compile
   (5–15 minutos na primeira vez; a versão certa do Rust é baixada sozinha):
   ```
   cargo build --release -p victory
   ```
4. Dê dois cliques em **`Jogar-VIctory-Poors.cmd`** e, na janela que abrir, **escolha o `Game.exe`** (ou
   `game_scarlett_master.exe`) do **seu** dump. O caminho fica salvo para as próximas vezes (apague `caminho-do-jogo.txt`
   para trocar).
   - Na primeira vez ele baixa sozinho, direto de quem fez, conferindo o SHA-256: o **Direct3D 12 novo da Microsoft** (Agility
     SDK, ~22 MB; **sem ele o Windows 10 fecha o jogo em segundos**) e o **FSR de PC da AMD** (~90 MB).
   - A primeira abertura de um `victory.exe` novo pode reiniciar sozinha uma vez (prepara o cache de pipelines).
   - As primeiras partidas compilam shaders e travam mais; melhora nas seguintes (o cache fica em `%LOCALAPPDATA%\VIctory`).
5. Jogue com **controle de Xbox** (ou outro que o Windows reconheça como XInput). Nas telas iniciais aperte **A**.
6. **Feche navegador, Discord, Steam e o que puder** antes de jogar: cada GB de RAM e de placa conta.
7. **Não pule cutscene** no prólogo (carregar tudo de uma vez estoura a RAM).

O save fica em `%LOCALAPPDATA%\VIctory\data\7952987A\saves`: **faça cópia dele de vez em quando**, versão experimental é
versão experimental.

Teclas: **F6** liga/desliga o modo *sem sombra*, **F1** abre o menu da camada, **F3** o painel. Os logs ficam em
`%LOCALAPPDATA%\victory\logs` (mande o mais novo se for reportar um problema).

## Problemas conhecidos (honesto)

- **A placa de 8 GB enche na cidade** (104–111% do orçamento): na maior parte do tempo segura, mas às vezes cai para
  **1–2 fps**, sobretudo **depois de abrir o mapa** e voltar. Uns 4,6 GB dela são alvos de render e memória que a camada
  não consegue soltar. É o próximo alvo.
- Texturas cinza ou borradas enquanto carregam; árvores piscando; **vidro do carro escuro à noite**; luz aproximada (não
  há ray tracing: os passes de RT ficam de fora), com alguns brilhos e pretos.
- O modo *sem sombra* (F6) tira ~45% dos draws na cidade, mas aqui quase não deu fps: está como opção.

## O que mudou em relação à VIctory-NVIDIA

Tudo com chave própria (`VICTORY_...`), comentada no código onde é lida. O atalho liga o conjunto que funcionou melhor.

**Imagem**
- **O FSR de PC da AMD no lugar do FSR4 do Xbox traduzido** (`VICTORY_FSR_UPSCALE=1`, `streamline/fsr/upscale.rs`): cada
  upscale do jogo é gravado pelo FidelityFX de PC com as entradas do jogo (vetores, jitter, câmera). Fim do fantasma. Ideia do
  DexNom / Marvisak #730.
  **A versão quem escolhe é a DLL da AMD, pela placa**: na RX 6600 ela usou a "4.1.2"; nas RX 9000 (RDNA4) ela pode usar
  o FSR 4 com IA que essas placas aceleram. O que saiu foi o FSR4 **do Xbox** traduzido pela camada (o do fantasma), que
  não é o mesmo FSR 4 de PC.
- **Modelos esticando corrigidos**: o *renderer port 2* (marca os registros de descritores que o jogo escreve) perdia ~300
  registros por frame porque as cópias (`memcpy`) só marcavam registros inteiros: agora marcam todo registro que tocam, e a
  varredura de reserva olha 64 páginas por frame.
- Luz aproximada limpa (`VICTORY_AMBIENT_CLEAN`, do PR #101 do cool_fox): sem quartos brancos e azuis onde entra sol.
- Textura esperando vira **cinza neutro** em vez de preto (PR #1179 da VIctory-NVIDIA).
- Saída 1080p sobre o perfil Series S (`VICTORY_OUTPUT`, do cool_fox), com o contexto do FidelityFX no tamanho certo.

**Memória (placa de 8 GB, 16 GB de RAM)**
- **Texturas em blocos de 4 MB** (`VICTORY_TEXTURE_POOL=1`, `VICTORY_POOL_BLOCK_MB=4`): criar textura deixou de ser uma
  alocação do driver cada (229 mil em 15 minutos): **travadas de 6,4 para 1,5 por minuto**. A textura nova vai para o bloco
  **mais cheio** (`VICTORY_POOL_FULLEST`), para os vazios voltarem à placa; a barreira de *aliasing* só em textura de bloco
  (as outras derrubavam o dispositivo).
- **Prioridade de residência** (`VICTORY_RESIDENCY_PRIORITY`): alvos de render e profundidade no máximo, buffers da placa
  alto, texturas normal. Quando a placa passa do orçamento, o Windows tira primeiro textura parada: a parte da GPU por frame
  caiu de 100–435 ms para 0–25 ms na mesma situação.
- **Recuperação** (`VICTORY_RECOVER`): placa acima do orçamento com a GPU lenta → solta as texturas paradas.
- **Lado da CPU das cópias na placa nunca preenchido** (`VICTORY_CARD_DIRECT=1`): **−1,3 GB de RAM**, o envio lê direto da
  memória do jogo.
- *Renderer port 1* (constantes lidas no lugar, do Belobug/cool_fox) com a correção de ordem: +5–14% de fps.
- Texturas nunca enviadas antes das revisitas (`VICTORY_TEXTURE_NEW_FIRST`, ideia do ka1qux), staging de texturas em blocos,
  corte de 3 níveis de mip nas texturas grandes (`VICTORY_TEXTURE_MIP_DROP`, do MiniVI).

**Ferramentas**
- `VICTORY_CARD_ACCOUNTING=1` e as linhas `host textures (every build)` / `texture blocks`: onde está a memória da placa.
- Modo *sem sombra* (F6 / `VICTORY_SKIP_SHADOWS`), amostrador de CPU do build diag que não derruba mais o jogo.

## Créditos

Isto é uma árvore de trabalho de muita gente, com um pouco por cima:

- **[VIctory](https://github.com/Marvisak/VIctory)** (Marvisak e colaboradores): a camada inteira.
- **[VIctory-NVIDIA](https://github.com/trustno1-coder/VIctory-NVIDIA)** (trustno1-coder), base desta versão, e o que ela
  traz de [foxhound](https://github.com/readmet3xt-lab/foxhound), fxceless, avatarmanz, DexNom e outros: veja
  [docs/README-VIctory-NVIDIA.md](docs/README-VIctory-NVIDIA.md).
- **[cool_fox](https://github.com/DoubleGhosty/cool_fox)**: correção de ordem do port 1, tamanho de saída, lista dos fios de
  cabelo, PR #101 da luz.
- **Belobug/VIctory-Belobug-AMD** (pelo espelho [Dxhiio/VIctory-Belobug-AMD](https://github.com/Dxhiio/VIctory-Belobug-AMD)):
  os renderer ports 1 e 2.
- **DexNom**: o FidelityFX de PC no lugar do do jogo. **ka1qux**: texturas novas primeiro. **MiniVI**: corte de mips.
- **AMD FidelityFX SDK**: baixado em tempo de uso, sob a licença da AMD (salva ao lado dos arquivos).
- Feito com [Claude Code](https://claude.com/claude-code), partida por partida, com quem jogou e contou o que viu.

## Licença

**GPL-3.0-or-later**, como a VIctory. Veja [LICENSE](LICENSE).

---

## English summary

**VIctory Poor's Edition** is a fork of [VIctory-NVIDIA](https://github.com/trustno1-coder/VIctory-NVIDIA) tuned for a
**budget AMD PC: RX 6600 8 GB, Ryzen 5 5600G, 16 GB DDR4-2400, Windows 10**. On that PC: no ghosting (AMD's own PC FSR upscaler
replaces the translated FSR4), 1080p output, no stretched models, **8–15 fps outside and 15–20 indoors**, and **~1.5 stutters a
minute instead of ~6.4** (textures cut from 4 MB blocks, residency priorities, CPU sides of card copies left unfilled). Still
open: the 8 GB card goes over its budget in the city (sometimes 1–2 fps, especially after the map). Needs a DirectX 12
Ultimate GPU (RX 6000+/RTX 20+), 8 GB VRAM, 16 GB RAM (32 recommended) and **your own dump**; no game files here. Build with
`cargo build --release -p victory`, run `Jogar-VIctory-Poors.cmd`. GPL-3.0-or-later.
