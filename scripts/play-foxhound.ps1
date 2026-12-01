# Starts your own copy of the title on foxhound with the settings tested on an RTX 4070 SUPER (Series X profile,
# 2560x1440 output, DLSS Quality when NVIDIA Streamline is set up).
#
#   .\scripts\play-foxhound.ps1 -Exe 'D:\MyDump\game_scarlett_master.exe'
#   .\scripts\play-foxhound.ps1 -Exe ... -Dlss off            the title's own upscaling, no DLSS
#   .\scripts\play-foxhound.ps1 -Exe ... -Dlss balanced -FrameGen
#   .\scripts\play-foxhound.ps1 -Exe ... -SeriesS             Series S profile (1280x720 inside, faster, softer)
#   .\scripts\play-foxhound.ps1 -Exe ... -Build diag          diagnostics build (slower; captures, timelines)
#   .\scripts\play-foxhound.ps1 -Exe ... -More @{VICTORY_AMBIENT_SPECULAR='0'}   add or override switches
#
# In the game, F1 opens a settings menu (arrow keys pick and change, Enter does it). What it saves goes to
# victory-settings.txt in the repository's folder and is applied here at every start, over the options above;
# delete that file to go back to them.
#
# Build first (README). Run from a normal window, not as administrator. Each run writes a log to
# %LOCALAPPDATA%\victory\logs. Every VICTORY_... switch is described in a comment where the code reads it.
param(
    [Parameter(Mandatory)][string]$Exe,
    [ValidateSet('diag', 'release')][string]$Build = 'release',
    [switch]$SeriesS,
    # 1440: output and scene 2560x1440 (Series X, the image is patched); 1080to1440: scene 1920x1080 upscaled by
    # the title; 4k: the stock Series X output (3840x2160).
    [ValidateSet('1440', '1080to1440', '4k')][string]$Res = '1440',
    # DLSS Super Resolution in place of the title's upscaling; needs NVIDIA Streamline (README).
    [ValidateSet('off', 'dlaa', 'quality', 'balanced', 'performance')][string]$Dlss = 'quality',
    # DLSS Frame Generation (RTX 40 or later, hardware-accelerated GPU scheduling on); needs DLSS.
    [switch]$FrameGen,
    # Frames shown for each one rendered with -FrameGen: 2 to 6 (more than 2 needs an RTX 50; the layer asks the
    # driver how many this card does and gives no more).
    [ValidateRange(2, 6)][int]$FrameGenX = 2,
    # Frame generation is made ready at every start with Streamline, on or off, so that the F1 menu switches it
    # and changes its amount while playing. Only with -FrameGenReady now: ready but off, Streamline's swap chain
    # held this PC's frames at 14 a second (20 without), so frame generation off is off unless asked.
    [switch]$FrameGenReady,
    # (The default now; still taken.)
    [switch]$NoFrameGenReady,
    # Which frame generation: auto (DLSS Frame Generation where it runs, else AMD's FSR 3), dlss, or fsr (FSR 3
    # even on an RTX 40/50; 2X only). FSR 3 needs AMD's FidelityFX DLLs (VICTORY_FIDELITYFX_DIR, else
    # amd-sdk\FidelityFX\bin here, where Get-AMD-FSR.cmd puts them) and, on Series X, DLSS for the upscaling (the title's own takes Series S sizes).
    [ValidateSet('auto', 'dlss', 'fsr')][string]$FgType = 'auto',
    # AMD's FSR upscaler of the PC (FSR 3.1 on an RX 6000) in place of the title's own upscaling, which is its
    # console FSR4 translated (ghosts and black squares at 8-10 fps): needs amd_fidelityfx_upscaler_dx12.dll (the
    # FidelityFX SDK's signedbin) in VICTORY_FIDELITYFX_DIR, else amd-sdk\FidelityFX\bin here. Not with DLSS.
    [switch]$FsrUpscale,
    # Renderer port 1 (VICTORY_PORT_CONSTANTS=1, port.rs; from Belobug/VIctory-Belobug-AMD via cool_fox): the title's
    # 185 MB 32-bit graphics heap (its ring of constants) read and written by the card in place, instead of a copy on
    # the card with its writes found and sent up (~17 MB a frame), fetched back and filled (~6 ms a frame there).
    # Indirect executions whose arguments lie there are clamped alone (cool_fox 2652705, eaad2f1, 76c4a28; else palms
    # and trees went missing while the camera moved). Off on 8 GB NVIDIA there (C++ exception #15); AMD has it on.
    [switch]$Port1,
    # Renderer port 2 (VICTORY_PORT_DESCRIPTORS=1; Belobug/VIctory-Belobug-AMD 9997d255 + 4cb90bee6, from the mirror
    # Dxhiio/VIctory-Belobug-AMD): the six stores with which the title fills draws' descriptor tables, and its memcpy /
    # memmove into the heap, are patched (bytes checked first) to mark the slots they write; the heaps' records then
    # look at the marked slots instead of every slot of every changed 64 KiB page (~1 million a frame here, ~16 ms of
    # the heap-sync thread). A fallback looks at 16 written pages a frame whole and logs any view record no mark told of.
    [switch]$Port2,
    # "Espelho" (phase 2, 2026-11-29): windows of title memory the card reads are the title's own pages, opened as host
    # heaps (VICTORY_PORT_VIEWS=1, port.rs), instead of copies in the PC's memory; the title's pages are given their
    # section's slices in address order where first mapped so that windows are one run of a section (xmem.rs
    # arrange_in_order, VICTORY_PAGES_IN_ORDER=1); windows go to the card's own memory first while it has room
    # (VICTORY_PORT_VIEWS_AFTER_CARD=1). For the RAM: the stutters walking are paging (free RAM 0.3-0.9 GB, 10-23
    # thousand pages/s read from disk, run rota-base-1).
    [switch]$Espelho,
    # The title's output at 1280x720 (VICTORY_OUTPUT, crates\victory-loader\src\resolution.rs from cool_fox a4d9895: its
    # settings' size replaced at load, byte-checked, and the back buffer pool's check jumped over). On Series S with
    # FidelityFX it renders at 2/3 of that (about 853x480 instead of 1280x720) before the upscaler: less than half the
    # pixels for the card, a softer picture. (VICTORY_DISPLAY_MODE does not change the title's size: its mode list is its own.)
    [switch]$Saida720,
    # Leaves out the programs that animate and draw hair strands (VICTORY_HAIR_STRANDS=0, pipeline\make.rs; cool_fox
    # leaves them out by default): an A/B of the card's time; hair may go missing.
    [switch]$SemCabelo,
    # Phase 2, change 12: starts with "sem sombra" on (VICTORY_SKIP_SHADOWS=1, shadow_skip.rs): draws into shadow
    # maps left out (fewer draws: the frame here is the CPU's). F6 turns it on and off while playing, with or
    # without this.
    [switch]$SemSombra,
    # Frames begin every 1/Fps s whatever the title asks (it asks 1/30). 1000, the default: no cap, a frame
    # begins as soon as the last is done. 30: the title's own rate.
    [ValidateRange(1, 1000)][int]$Fps = 1000,
    # Every shader and the loading pipelines made first (`victory preload`), then the game; the F1 menu's
    # PRELOAD SHADERS starts this again with it.
    [switch]$Preload,
    # Before the game starts, make only the pipelines earlier runs drew with (`victory warm --used`), with this
    # start's switches: the full preload makes every pipeline the title ever created (83,577 on an RX 6600: about
    # two hours at 1,000 a minute and a half), most of which a session never draws with.
    [switch]$WarmUsed,
    # 8 GB card, 16 GB of RAM (RX 6600 here): the starting profile of docs/windows-memory.md, where an 8 GB
    # RTX 3060 Ti first showed the 3D street scene: two pipeline workers (less commit while the world loads),
    # 1,536 MB of the card kept for render targets (not 3,072), synchronous recording (VICTORY_THIN=0,
    # VICTORY_JOIN_PARTS=1) and 30 frames a second unless -Fps says otherwise.
    [switch]$Perfil8GB,
    # Experimental: title memory outside buffers read by the card where it is (VICTORY_INPLACE=1) instead of a
    # host copy of it in the PC's RAM ("windows outside buffers": 2,432 MB at a device removal, run 013136), with
    # the fork's probe of what the driver makes of it. Stage 2 (buffers too) is not safe with the relay's late
    # wait, which the launcher turns on.
    [switch]$InPlace,
    [switch]$PortViews,
    # The grid of windows of title memory outside buffers, in KiB (64 to 4096, a power of two; the layer's default
    # is 4096). shadow.rs: 803 windows held 3.3 GB where all that was ever asked for in them lay within 1.6 GB.
    [ValidateSet(0, 64, 128, 256, 512, 1024, 2048, 4096)][int]$WindowKB = 0,
    # Windows of asks without a length begin at the ask, not at the 4 MiB line below it (VICTORY_WINDOW_TAILS=1;
    # pays with -WindowKB under 4096). Diag run 022728 (RX 6600, cutscene): 3,828 MB of windows alive where what was
    # asked for in them lay within 2,009 MB; 574 windows, 2,296 MB, came from asks without a length.
    [switch]$WindowTails,
    # A descriptor slot's ask (and the pass that brings its copy up to date) takes a window that is there already and
    # holds its range, instead of a window of its own (VICTORY_WINDOW_SHARE=1, shadow.rs `share`). Diag run at the
    # heist's start: 3,324 MB of windows over 1,884 MB of title memory, 3.3 GB of them held by slots. Pays only with
    # -WindowKB under 4096 or -WindowTails.
    [switch]$WindowShare,
    # With -Perfil8GB: top levels left out of textures of 1024x1024 and up (0 to 3; 0: none).
    [ValidateRange(0, 3)][int]$MipDrop = 2,
    # victory-max (2026-11-28): with -Perfil8GB, everything as far as it goes to keep the shared memory and the RAM
    # down in the open world (run 053230: the shared memory grew 4.2 -> 7.6 GB in 2.5 min while running, RAM at
    # its end, 84,000 pages a second read). Then give quality back step by step until it breaks.
    [switch]$Max,
    [hashtable]$More = @{},
    # Internal F1 restart transport: data only, never evaluated as PowerShell code.
    [string]$RestartProfile
)
# Restore the original explicit arguments before applying saved menu choices.
# JSON inside Base64 keeps nested -More values, quotes and spaces intact.
if ($RestartProfile) {
    $decoded = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($RestartProfile)) | ConvertFrom-Json
    $restored = @{ Exe = $Exe }
    foreach ($entry in $decoded.PSObject.Properties) {
        $name = $entry.Name
        if ($name -in 'Exe', 'RestartProfile', 'Preload' -or -not $MyInvocation.MyCommand.Parameters.ContainsKey($name)) {
            throw "Invalid restart profile argument: $name"
        }
        if ($name -eq 'More') {
            $overrides = @{}
            foreach ($pair in $entry.Value.PSObject.Properties) { $overrides[$pair.Name] = $pair.Value }
            $restored[$name] = $overrides
        } elseif ($MyInvocation.MyCommand.Parameters[$name].ParameterType -eq [System.Management.Automation.SwitchParameter]) {
            if ($entry.Value -isnot [bool]) { throw "Invalid restart switch: $name" }
            $restored[$name] = $entry.Value
        } else {
            $restored[$name] = $entry.Value
        }
    }
    & $PSCommandPath @restored
    return
}
# Capture only explicitly bound options (not values changed by the menu or
# defaults). Preload is one-shot and is requested separately by the menu.
$restartOptions = @{}
foreach ($name in $PSBoundParameters.Keys) {
    if ($name -in 'Exe', 'RestartProfile', 'Preload') { continue }
    $value = $PSBoundParameters[$name]
    $restartOptions[$name] = if ($value -is [System.Management.Automation.SwitchParameter]) { $value.IsPresent } else { $value }
}
$restartToken = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $restartOptions -Compress -Depth 8)))
$repo = Split-Path $PSScriptRoot -Parent
# The F1 menu's "PRELOAD SHADERS" restarts this with -Preload (and VICTORY_PRELOAD=1, read here before the
# switches below are cleared).
$preload = $Preload -or $env:VICTORY_PRELOAD -eq '1'
# What the F1 menu saved: its own choices (VICTORY_MENU_...) stand in for this script's options, and its
# switches go over the settings below. An empty value unsets a switch.
$menuFile = Join-Path $repo 'victory-settings.txt'
$menu = [ordered]@{}
if (Test-Path -LiteralPath $menuFile) {
    foreach ($line in Get-Content -LiteralPath $menuFile) {
        if ($line -match '^\s*(VICTORY_[A-Z0-9_]+)\s*=(.*)$') { $menu[$Matches[1]] = $Matches[2].Trim() }
    }
}
$fpsWanted = $Fps
if ($menu.Contains('VICTORY_MENU_CONSOLE')) { $SeriesS = $menu['VICTORY_MENU_CONSOLE'] -eq 'series-s' }
if ($menu['VICTORY_MENU_RES'] -in '1440', '1080to1440', '4k') { $Res = $menu['VICTORY_MENU_RES'] }
if ($menu['VICTORY_MENU_DLSS'] -in 'off', 'dlaa', 'quality', 'balanced', 'performance') { $Dlss = $menu['VICTORY_MENU_DLSS'] }
$timesWanted = $FrameGenX
if ($menu.Contains('VICTORY_MENU_FRAMEGEN')) {
    # 0: off; 2 to 6: that many frames shown for each one rendered (1, from an older file: 2).
    $FrameGen = $menu['VICTORY_MENU_FRAMEGEN'] -match '^[1-6]$'
    if ($menu['VICTORY_MENU_FRAMEGEN'] -match '^[2-6]$') { $timesWanted = [int]$menu['VICTORY_MENU_FRAMEGEN'] }
}
if ($menu['VICTORY_MENU_FG_TYPE'] -in 'auto', 'dlss', 'fsr') { $FgType = $menu['VICTORY_MENU_FG_TYPE'] }
if ($menu['VICTORY_MENU_FPS'] -match '^\d+$' -and [int]$menu['VICTORY_MENU_FPS'] -ge 1 -and [int]$menu['VICTORY_MENU_FPS'] -le 1000) { $fpsWanted = [int]$menu['VICTORY_MENU_FPS'] }
$settings = @{
    # Submission and copy machinery
    VICTORY_THIN = '1'; VICTORY_JOIN_PARTS = '8'; VICTORY_RELAY = '2'; VICTORY_RELAY_COPY = '1'; VICTORY_WIDE_BACK = '1'
    VICTORY_CARD_REHASH_RUNS = '1'; VICTORY_JOIN_COPIES = '1'; VICTORY_CARD_STEPS = '2'; VICTORY_CARD_AWAKE = '1'
    VICTORY_CARD_BUFFERS_MIN_KB = '64'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_INDIRECT_BATCH = '2'
    VICTORY_UPLOAD_AHEAD = '1'; VICTORY_SHOW_AFTER = '1'; VICTORY_MAP_THREADS = '1'
    # Shader writes into big write-combined copies stay on the card (-5 ms a frame)
    VICTORY_WC_NO_BACK = '1'; VICTORY_WC_NO_BACK_MIN_KB = '1024'
    # The title's page-mapping copies kept without Windows views (no cutscene freezes at scene cuts)
    VICTORY_SOFT_VIEWS = 'copies'
    # Textures: pool with no blocks made ahead, 16 ms a pass, no catch-up, levels not on demand (sharp)
    VICTORY_TEXTURE_POOL = '1'; VICTORY_RIPE_BLOCKS = '0'; VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_TEXTURE_CATCHUP = '0'
    VICTORY_TEXTURE_STAGE_MS = '16'; VICTORY_LEVELS_ON_DEMAND = '0'
    VICTORY_PRELUDE_UPLOADS = '1'; VICTORY_SHOW_NEW_LATER = '1'; VICTORY_POOL_SMALL = '0'; VICTORY_TABLED_REREAD = '1'
    VICTORY_QUEUE_HOST_TEXTURES = '0'
    # Descriptor heaps' records
    VICTORY_HEAP_SYNC_FIRST = '1'; VICTORY_SYNC_IN_PLACE = '1'; VICTORY_SPANS_QUICK = '1'; VICTORY_SYNC_FINE = '1'
    VICTORY_HEAP_SYNC_AT_SUBMIT = '1'
    # Light without the title's ray tracing: an estimate of indirect light and of reflections
    VICTORY_AMBIENT = '0.8'; VICTORY_AMBIENT_AIR = '1.5'; VICTORY_AMBIENT_SPECULAR = '1'
    # Pixel programs keep the console's early depth test
    VICTORY_EARLY_DEPTH = '1'
    # Left out: the decal heap's defragmentation (5.6 ms of GPU a frame) and the heat-haze pass (smeared blocks)
    VICTORY_LEAVE_OUT = '02384a60fda6f2d0,731a39171b568298'
    # Pipelines the title makes are written down, so `victory warm` can make them ahead
    VICTORY_PIPELINE_BOOK = '1'
    # Memory stack (skornuta): unused texture slots given back, old allocators taken anew, small buffers packed
    VICTORY_SLOT_EVICT = '1'
    VICTORY_ALLOCATOR_TRIM = '1'
    VICTORY_BUDGET_PACK = '1'
}
if (-not $SeriesS) {
    if ($Res -eq '1440') { $settings.VICTORY_NATIVE_1440P = '1' }
    elseif ($Res -eq '1080to1440') { $settings.VICTORY_RENDER_1080P = '1' }
}
if ($Dlss -ne 'off') {
    # NVIDIA's files: where VICTORY_STREAMLINE_DIR says, else where Get-NVIDIA-DLSS.cmd puts them.
    $sl = if ($env:VICTORY_STREAMLINE_DIR) { $env:VICTORY_STREAMLINE_DIR } else { Join-Path $repo 'nvidia-sdk\Streamline\bin\x64' }
    if (Test-Path (Join-Path $sl 'sl.interposer.dll')) {
        $settings.VICTORY_DLSS = '1'; $settings.VICTORY_DLSS_MODE = $Dlss; $settings.VICTORY_STREAMLINE_DIR = $sl
        if ($FrameGen) { $settings.VICTORY_FRAMEGEN = '1'; $settings.VICTORY_FRAMEGEN_X = [string]$timesWanted }
        elseif ($FrameGenReady -and -not $NoFrameGenReady) { $settings.VICTORY_FRAMEGEN = '1'; $settings.VICTORY_FRAMEGEN_X = '0' }   # ready, off
        # Frame generation takes 1.5 to 2 GB of the card's memory, which the layer otherwise fills with textures up
        # to nine tenths of its budget (on a 12 GB card it then ran out: no generated frames). On from the start, it
        # is left a fifth of the budget; ready but off, a little less is held back.
        if ($settings.VICTORY_FRAMEGEN -eq '1') { $settings.VICTORY_TEXTURE_ROOM_PERCENT = if ($FrameGen) { '80' } else { '86' } }
    } else {
        Write-Host "No NVIDIA files in ${sl}: running without DLSS and frame generation. Get-NVIDIA-DLSS.cmd in the"
        Write-Host "repository folder fetches them from NVIDIA once (about 70 MB); VICTORY_STREAMLINE_DIR names another folder."
    }
}
# AMD FSR 3 frame generation: made ready as DLSS Frame Generation is (on, or ready and off for the F1 menu).
# auto: the layer uses it only where DLSS Frame Generation does not run; fsr: DLSS Frame Generation is not asked.
if ($FgType -ne 'dlss' -and ($FrameGen -or ($FrameGenReady -and -not $NoFrameGenReady))) {
    $fx = if ($env:VICTORY_FIDELITYFX_DIR) { $env:VICTORY_FIDELITYFX_DIR } else { Join-Path $repo 'amd-sdk\FidelityFX\bin' }
    # Asked whatever is here: the layer checks the files and the card, and the start's notice (on the picture for
    # its first 30 s, and in this window) says what runs and why not. On Series X without DLSS it stays off: the
    # title's own upscaling, which it needs, takes the Series S sizes only.
    $settings.VICTORY_FSR_FRAMEGEN = '1'; $settings.VICTORY_FIDELITYFX_DIR = $fx
    if (-not (Test-Path (Join-Path $fx 'amd_fidelityfx_framegeneration_dx12.dll'))) {
        Write-Host "No AMD FSR 3 files in ${fx}: Get-AMD-FSR.cmd in the repository's folder fetches them from AMD (about"
        Write-Host '30 MB, once). Needed only on cards without DLSS frame generation, or with FSR 3 chosen in F1.'
    }
    if ($FgType -eq 'fsr') { $settings.Remove('VICTORY_FRAMEGEN') }
    if (-not $settings.VICTORY_FRAMEGEN_X) { $settings.VICTORY_FRAMEGEN_X = if ($FrameGen) { [string]$timesWanted } else { '0' } }
    if (-not $settings.VICTORY_TEXTURE_ROOM_PERCENT) { $settings.VICTORY_TEXTURE_ROOM_PERCENT = if ($FrameGen) { '80' } else { '86' } }
}
if ($FsrUpscale) {
    $fx = if ($env:VICTORY_FIDELITYFX_DIR) { $env:VICTORY_FIDELITYFX_DIR } else { Join-Path $repo 'amd-sdk\FidelityFX\bin' }
    $settings.VICTORY_FSR_UPSCALE = '1'; $settings.VICTORY_FIDELITYFX_DIR = $fx
    if (-not (Test-Path (Join-Path $fx 'amd_fidelityfx_upscaler_dx12.dll'))) {
        Write-Host "No amd_fidelityfx_upscaler_dx12.dll in ${fx}: the title's own upscaling runs (the FidelityFX SDK's"
        Write-Host 'Kits\FidelityFX\signedbin has it, from AMD).'
    }
}
if ($Port1) { $settings.VICTORY_PORT_CONSTANTS = '1' }
if ($Port2) { $settings.VICTORY_PORT_DESCRIPTORS = '1' }
if ($Espelho) {
    $settings.VICTORY_PORT_VIEWS = '1'
    $settings.VICTORY_PAGES_IN_ORDER = '1'
    $settings.VICTORY_PORT_VIEWS_AFTER_CARD = '1'
}
if ($Saida720) { $settings.VICTORY_OUTPUT = '1280x720' }
if ($SemCabelo) { $settings.VICTORY_HAIR_STRANDS = '0' }
if ($SemSombra) { $settings.VICTORY_SKIP_SHADOWS = '1' }
if ($Perfil8GB) {
    $settings.VICTORY_PIPELINE_WORKERS = '2'
    $settings.VICTORY_CARD_ROOM_FOR_TARGETS_MB = '1536'
    $settings.VICTORY_THIN = '0'
    $settings.VICTORY_JOIN_PARTS = '1'
    # The PC's RAM is what runs out (measured 2026-11-28, run 015712): entering the world the process went from
    # 8 to 19.9 GB private, its GPU memory in the PC's RAM ("shared") from 1.5 to 7.6 GB, free RAM to 10 MB, and
    # the device was removed. What the card cannot hold of its budget lands in that shared memory, pinned. So:
    # Tried and left out (run 020137): texture levels on demand (VICTORY_LEVELS_ON_DEMAND=1, tier 3 on this
    # card) with textures at 80 % of the budget moved nothing that matters: shared 7.6 -> 7.2 GB, the card still
    # 7,281 of 7,307 MB in use (render targets, buffer copies), and the device was removed all the same when free
    # RAM reached zero. The fork needs about 17-19 GB of RAM in all here; settings do not close that gap.
    # From MiniVI (Androtim/MiniVI f3c0c33): DirectStorage staging at 64 MB, not 256 (the title asks for 32).
    # The layer keeps at most 128 MB of snapshot buffers on PCs of 32 GB or less. MiniVI's trims of idle host lists
    # and snapshots each second under RAM pressure are off (VICTORY_LIST_PRESSURE_TRIM=1 / VICTORY_SNAPSHOT_PRESSURE_TRIM=1
    # turn them on): on 16 GB the pressure lasts the whole game, and the lists made again cost 4.7 ms a frame in bursts.
    $settings.VICTORY_DSTORAGE_STAGING_MB = '64'
    # No new textures once the card's use, as the system counts it, reaches 97 % of its budget (resource.rs
    # `hard_line`): run 032336 went on to 7,724 MB of a 7,379 MB budget (1.1 GB of the texture blocks free in pieces
    # too small), the rest went to the PC's shared memory, and the device was removed past that budget (7,230 MB).
    $settings.VICTORY_TEXTURE_HARD_PERCENT = '97'
    # Textures each in an allocation of their own, not cut from 64 MB blocks (pool.rs): run 034121 had 1.2-1.5 GB of the
    # blocks free in pieces while the card stood at 7.7 GB of a 7.4 GB budget with the texture queue stopped, and the
    # device was removed when what spilled into the shared memory passed its budget. Slower texture creation.
    $settings.VICTORY_TEXTURE_POOL = '0'
    # Texture staging still cut from 64 MB blocks of the PC's memory (pool.rs `staging_on`): with the texture pool
    # off each texture also had an upload buffer of its own, a driver allocation on the threads recording the frame
    # (diag-opt1: 56,698 upload buffers, 19.5 GB, in six minutes; about 15 % of a core in upload_buffer).
    $settings.VICTORY_STAGING_POOL = '1'
    # Host copies of textures of 1024x1024 and up start -MipDrop levels down (resource.rs `texture_mip_drop`, after
    # MiniVI and fxceless/victory-fork #610: about 1 GB of an 8 GB card freed at 1, 0.9 GB more at 2). Blurrier.
    $settings.VICTORY_TEXTURE_MIP_DROP = [string]$MipDrop
    # The wall on 16 GB is the memory the card shares with the PC (its budget is half the RAM, 7,230 MB): the device
    # was removed at 7.68 GB as the open world loaded, twice, with the card itself at 5.8 of 7.4 GB (runs 044232,
    # 050051). The CPU sides of copies in the card's memory were buffers in that shared memory that the card never
    # reads with own sends (916 MB of them): now plain memory (shadow.rs `plain_sides`). And windows outside buffers
    # go to the card up to 512 MB while it is under 92 % of its budget (it was 80 %, which the card stood at).
    $settings.VICTORY_CARD_PLAIN_SIDES = '1'
    $settings.VICTORY_CARD_WINDOWS_ROOM_PERCENT = '92'
    # Run 051801 got through the heist and died at the escape cutscene with the shared memory at 7.50 GB and the card
    # full (6,799 MB of 7,376, textures waiting): more windows can leave the shared memory only if the card has room.
    # So the console is told its television is 1080p (the default is 3840x2160: the Series S made its interface and
    # output for 4K), textures go two levels down (-MipDrop 2), and windows get up to 1 GB of the card.
    $settings.VICTORY_CARD_WINDOWS_MB = '1024'
    $settings.VICTORY_DISPLAY_MODE = '1920x1080'
    if ($Max) {
        # Textures three levels down, a 720p television, textures held under 80 % of the card so that up to 2 GB of
        # windows and 2 GB of title buffer copies (CPU sides in plain memory) leave the shared memory for the card,
        # and windows cut on a 128 KiB grid.
        $settings.VICTORY_TEXTURE_MIP_DROP = '3'
        $settings.VICTORY_DISPLAY_MODE = '1280x720'
        # Textures first (phase 2, change 3, runs 083212 and 181026): with windows allowed on the card up to 95 % of
        # its budget and textures only under 80 %, windows took every byte the sweep freed and the card stood at
        # ~97 % from the world's first frame: 15,000-27,000 texture slots due, the oldest waiting 100-780 frames
        # (up to a minute and a half at 8 fps): surfaces black or blurry until they load. Now windows go to the card
        # only under 75 % (the rest stay in the shared memory, at ~4.2 of its 7.2 GB since converge) and textures
        # may take it up to 88 %.
        $settings.VICTORY_TEXTURE_ROOM_PERCENT = '88'
        $settings.VICTORY_CARD_WINDOWS_MB = '2048'
        $settings.VICTORY_CARD_WINDOWS_ROOM_PERCENT = '75'
        $settings.VICTORY_CARD_BUFFERS_MB = '2048'
        $WindowKB = 128
        # Windows only table slots hold, unread through their tables for 90 frames, lose those slots (made again by
        # the next draw that reads them) once the shared memory is over 82 % of its budget, until under 72 %, so that
        # the sweep lets them go (shadow.rs `window_evict`). EVER: a table's slot at any time, not only lately.
        $settings.VICTORY_WINDOW_EVICT = '1'
        # Phase 2: the shared memory stands at ~3.8-5.1 GB of 7.2 since converge, so at 82 % this never ran; the PC's
        # RAM ran out first in town (paging, the drops). From 55 % (about 4 GB) down to 45 % windows unread through
        # their tables for 90 frames are let go (made again by the next draw that reads one). Idle at home it does
        # not start (shared under 55 %): no change there (run janelas-55).
        # Phase 2, change 6: the light stand-in bounded as in cool_fox PR #101 (ambient.rs `clean`): rooms went white
        # and blue where the sun came in. VICTORY_AMBIENT_CLEAN=0 (with -More) has it as before.
        $settings.VICTORY_AMBIENT_CLEAN = '1'
        # Phase 2, change 7: the CPU sides of copies in the card's memory (1.4-1.9 GB of plain memory) are left
        # unfilled, so no RAM, and what goes up is read from title memory at the send (shadow.rs `direct`); a copy a
        # shader is declared to write gets its side filled then. The drops to 1-5 fps were the RAM running out (paging).
        # VICTORY_CARD_DIRECT=0 (with -More) has it as before.
        $settings.VICTORY_CARD_DIRECT = '1'
        # Phase 2, change 10 (2026-11-29, "lower graphics, but stable"): in run 000757 the card stood over its budget
        # (7,322 of 7,147 MB, textures waiting = black surfaces) and windows were pushed off it into the RAM (0.6 ->
        # 2.3 GB in 20 minutes: the paging, the stutters). A window on the card costs no RAM (VICTORY_CARD_DIRECT), so
        # the card goes to windows first: textures capped at 256 texels a side (resource.rs `texture_max_size`; with
        # MipDrop 3 the 1024+ ones were capped already, the 512 ones not), windows up to 88 % of the card's budget,
        # textures up to 85 %. Textures never uploaded go before the looks again at uploaded ones (descriptor/host.rs
        # `new_first`: 7,296 of 7,374 slots due were such looks). Undo with -More: VICTORY_TEXTURE_MAX_SIZE = '16384' (no
        # cap), VICTORY_TEXTURE_NEW_FIRST = '0', VICTORY_CARD_WINDOWS_ROOM_PERCENT = '75', VICTORY_TEXTURE_ROOM_PERCENT = '88'.
        # (VICTORY_TEXTURE_MAX_SIZE = '256' removed 2026-11-29 00:50: the device was removed with an invalid call right
        # after the first decoration bake of a character with tattoos, at the menu (log 004846). Not on until the bake's
        # textures are kept out of the cap.)
        $settings.VICTORY_TEXTURE_NEW_FIRST = '1'
        # Run 005227 (88/85): windows on the card still fell from 1,172 to 740 MB and those in the RAM rose from 431 to
        # 2,287 MB in 11 minutes, the card at 7,063 of 7,241 MB: textures took the room first. So 92/78.
        $settings.VICTORY_CARD_WINDOWS_ROOM_PERCENT = '92'
        $settings.VICTORY_TEXTURE_ROOM_PERCENT = '78'
        # Phase 2, change 12 (run 012406, 92/78): the same again. Textures came in during the first two minutes (the
        # card at 6.6-7.0 of 7.2 GB from 01:26 on), so windows on the card fell from 1,206 to 640 MB and those in the
        # RAM rose to 2.2 GB; the shared memory went 3.5 -> 5.1 GB, the RAM free to 0.7 GB, 11,000-20,000 pages a
        # second read from the disk: 6.4 stutters a minute. Textures now only under 60 % of the card (idle ones are let
        # go down to that line; one waiting shows grey), so windows keep the card (they cost no RAM there). Blurrier,
        # more grey while loading. Undo with -More: VICTORY_TEXTURE_ROOM_PERCENT = '78'.
        $settings.VICTORY_TEXTURE_ROOM_PERCENT = '60'
        # Change 13 (run 024813, diag): at 60 the card still stood at 6.4-6.6 GB in use (textures in use do not leave), windows on the card
        # rose only to 1.1-1.4 GB and the shared memory fell 0.3-0.6 GB, while twice the textures waited (due: median 12,172 against
        # 6,730 at 78): greyer for little RAM. Back to 78; windows may take the card up to 95 % (textures stop at 78, their hard line is 97).
        $settings.VICTORY_TEXTURE_ROOM_PERCENT = '78'
        $settings.VICTORY_CARD_WINDOWS_ROOM_PERCENT = '95'
        $settings.VICTORY_WINDOW_EVICT_PERCENT = '55'
        $settings.VICTORY_WINDOW_EVICT_LOW_PERCENT = '45'
        $settings.VICTORY_WINDOW_EVICT_FRAMES = '90'
        $settings.VICTORY_WINDOW_EVICT_EVER = '1'
        # Run 055458 (open world): 5,530 MB of windows over 3,337 MB of title memory, all shown by slots and held by the
        # heap pass, so window_evict found none to take. Slots that show a copy the pass does not bring up to date (a
        # shorter tail after a longer one was made) are made again on the current copy (draw.rs `remake_stale`).
        $settings.VICTORY_HEAP_REMAKE_STALE = '1'
        # Run 061157: only 4 slots were ever made again, while 5,744 MB of windows lay over 3,542 MB of title memory:
        # the share's name -> window note kept every shorter window alive with its slots. Asks now always take the
        # longest window that holds them (shadow.rs `converge`), and the pass moves their slots onto it.
        $settings.VICTORY_WINDOW_CONVERGE = '1'
        # Idle host lists (their command allocators are in the shared memory) destroyed only once the shared memory
        # is over 85 % of its budget (list.rs `trim_on_shared`): rare, unlike the trim each second under RAM pressure.
        $settings.VICTORY_LIST_SHARED_TRIM_PERCENT = '85'
    }
    if (-not $PSBoundParameters.ContainsKey('Fps') -and -not $menu.Contains('VICTORY_MENU_FPS') -and $fpsWanted -ge 1000) { $fpsWanted = 30 }
}
if ($InPlace) {
    $settings.VICTORY_INPLACE = '1'
    $settings.VICTORY_INPLACE_PROBE = '1'
}
# Experimental: windows of view memory (the page pool) used in place too, through a view of ours of only their
# pages (crates/victory-gpu/src/port.rs, VICTORY_PORT_VIEWS), instead of a pinned copy in the PC's RAM.
if ($PortViews) { $settings.VICTORY_PORT_VIEWS = '1' }
if ($WindowKB -gt 0) { $settings.VICTORY_WINDOW_KB = [string]$WindowKB }
if ($WindowTails) { $settings.VICTORY_WINDOW_TAILS = '1' }
if ($WindowShare) { $settings.VICTORY_WINDOW_SHARE = '1' }
if ($fpsWanted -gt 0) { $settings.VICTORY_FRAME_INTERVAL_US = [string][int][math]::Round(1000000 / $fpsWanted) }
foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }
# Saved menu choices override the base profile only for keys explicitly saved.
# All other launcher overrides remain intact across a restart.
foreach ($k in $menu.Keys) {
    if ($k -like 'VICTORY_MENU_*') { continue }
    if ($menu[$k]) { $settings[$k] = $menu[$k] } else { $settings.Remove($k) }
}
$console = if ($SeriesS) { 'series-s' } else { 'series-x' }
# For the menu: what it shows as the current choices, where it saves, and how it starts the game again
# Keep the original argument profile, including -More, for every restart.
$settings.VICTORY_MENU_CONSOLE = $console
$settings.VICTORY_MENU_RES = $Res
$settings.VICTORY_MENU_DLSS = if ($settings.VICTORY_DLSS -eq '1') { $Dlss } else { 'off' }
$settings.VICTORY_MENU_FRAMEGEN = if ($settings.VICTORY_FRAMEGEN -eq '1' -or $settings.VICTORY_FSR_FRAMEGEN -eq '1') { [string]$settings.VICTORY_FRAMEGEN_X } else { '0' }
$settings.VICTORY_MENU_FG_TYPE = $FgType
$settings.VICTORY_MENU_FPS = [string]$fpsWanted
$settings.VICTORY_MENU_FILE = $menuFile
$settings.VICTORY_MENU_PLAY = $MyInvocation.MyCommand.Path
$settings.VICTORY_MENU_ARGS = "-Exe '$($Exe -replace "'", "''")' -RestartProfile $restartToken"

$victory = Join-Path $repo "target\$Build\victory.exe"
if (-not (Test-Path $victory)) {
    # Not built yet: built here, once.
    if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { Write-Host "No $victory, and no cargo to build it with: install Rust (README), then start this again."; return }
    Write-Host 'Building the layer (a few minutes the first time) ...'
    Push-Location $repo
    try {
        if ($Build -eq 'diag') { cargo build --locked --profile diag -p victory --features diagnostics }
        else { cargo build --release --locked -p victory }
    } finally { Pop-Location }
    if (-not (Test-Path $victory)) { Write-Host "The build did not make $victory."; return }
}
if (-not (Test-Path -LiteralPath $Exe)) { Write-Host "No $Exe."; return }
# Switches left over in this window are cleared; path settings stay (victory.toml gives them otherwise).
$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR', 'VICTORY_STREAMLINE_DIR', 'VICTORY_FIDELITYFX_DIR'
Get-ChildItem Env:VICTORY_* -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $paths } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }

$logs = Join-Path $env:LOCALAPPDATA 'victory\logs'; New-Item -ItemType Directory -Force $logs | Out-Null
$log = Join-Path $logs ('victory-nvidia-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
$writer = [IO.StreamWriter]::new($log, $false, [Text.UTF8Encoding]::new($false)); $writer.AutoFlush = $true
$writer.WriteLine("# console=$console build=$Build preload=$preload switches: " + (($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '))
Write-Host "Log: $log"
Push-Location $repo   # victory.toml is read from here
try {
    if ($preload) {
        # With this start's switches (the translations depend on them); its lines go to the log too.
        Write-Host 'Preloading shaders before the game starts. This takes a while (see the lines below).'
        $began = Get-Date
        # (Split-Path -LiteralPath with -Parent: no such parameter set in Windows PowerShell 5.1.)
        & $victory preload ([IO.Path]::GetDirectoryName($Exe)) 2>&1 | ForEach-Object { $line = "$_"; $writer.WriteLine("# preload: $line"); $line }
        $how = if ($LASTEXITCODE -eq 0) { 'done' } else { "ended with code $LASTEXITCODE" }
        $said = 'Preload {0} after {1:N1} min. Starting the game.' -f $how, ((Get-Date) - $began).TotalMinutes
        $writer.WriteLine("# $said"); Write-Host $said
    }
    if ($WarmUsed) {
        Write-Host 'Making the pipelines earlier runs drew with, before the game starts.'
        $began = Get-Date
        & $victory warm --used 2>&1 | ForEach-Object { $line = "$_"; $writer.WriteLine("# warm: $line"); $line }
        $said = 'Warm (used) ended with code {0} after {1:N1} min. Starting the game.' -f $LASTEXITCODE, ((Get-Date) - $began).TotalMinutes
        $writer.WriteLine("# $said"); Write-Host $said
    }
}
finally { Pop-Location }
Push-Location $repo
try { & $victory run $Exe --console $console --execute 2>&1 | ForEach-Object { $line = "$_"; $writer.WriteLine($line); $line } }
finally { Pop-Location; $writer.Dispose() }
