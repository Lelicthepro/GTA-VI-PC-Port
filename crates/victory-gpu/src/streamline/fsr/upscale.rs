//! AMD's FSR upscaler of the PC in place of the title's own FidelityFX
//! upscaling (`VICTORY_FSR_UPSCALE=1`), where DLSS does not take it: the
//! FidelityFX SDK's signed provider `amd_fidelityfx_upscaler_dx12.dll`
//! (FSR 3.1 on cards without FSR 4, such as an RX 6600), from the same folder
//! as the frame generation's DLLs (`VICTORY_FIDELITYFX_DIR`, else a
//! `fidelityfx` folder beside our exe).
//!
//! Why: the title's own upscaler is its console FSR4, whose passes are
//! translated shaders (some not at all: the upstream README says its picture
//! is wrong), and at the 8-10 frames a second of a 16 GB PC its history
//! smears the picture ("ghosts everywhere, black squares at the edges",
//! RX 6600, 2026-11-28). DLSS takes its place on NVIDIA cards; this is the
//! same on any card, after DexNom's fork (DexNom/VIctory,
//! `crates/victory-hle/src/modules/fidelityfx.rs`, GPL-3.0-or-later), which
//! serves the title's FidelityFX with the PC's: the title's own context still
//! answers its queries and configuration; each upscale dispatch is recorded
//! at its place in the title's list with a context of ours made for the
//! title's (its flags and largest sizes) on the host device, from the host
//! copies of the same textures into the same output, with the title's jitter,
//! motion-vector scale, camera, exposure, reset and sharpening.
//!
//! Anything missing (the switch, the DLL, its signature, a context, a
//! texture) leaves the title's own upscaling, with a line in the log; after
//! [`GIVE_UP`] upscalings in a row that did not record, the title's own runs
//! for the rest of the run.

use std::collections::HashMap;
use std::ffi::{CStr, c_void};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering::Relaxed};
use std::sync::{Mutex, OnceLock};

use windows::core::Interface;

use super::super::{COLOUR, DEPTH, EXPOSURE, MOTION, OUTPUT, REACTIVE, Taken, Upscale, plan};
use super::{CREATE_BACKEND_DX12, CreateBackend, Header, Library, OK, Resource};

/// The provider, which has the API's five functions itself.
const DLL: &str = "amd_fidelityfx_upscaler_dx12.dll";

const CREATE_UPSCALE: u64 = 0x1_0000;
const DISPATCH_UPSCALE: u64 = 0x1_0001;
const QUERY_PROVIDER_VERSION: u64 = 6;
/// `FFX_UPSCALE_ENABLE_DEBUG_CHECKING`: the provider reports what it finds
/// wrong with the inputs through the message callback.
const DEBUG_CHECKING: u32 = 1 << 7;
/// The transparency and composition mask.
const TRANSPARENCY: usize = 5;

/// Upscalings in a row that did not record before the title's own runs again
/// for good.
const GIVE_UP: u32 = 30;

/// `ffxCreateContextDescUpscale`.
#[repr(C)]
struct CreateUpscale {
    header: Header,
    flags: u32,
    max_render: [u32; 2],
    max_output: [u32; 2],
    message: Option<unsafe extern "C" fn(kind: u32, text: *const u16)>,
}

/// `ffxQueryGetProviderVersion`.
#[repr(C)]
struct ProviderVersion {
    header: Header,
    id: u64,
    name: *const std::ffi::c_char,
}

/// `ffxDispatchDescUpscale` (the C `bool`s are bytes).
#[repr(C)]
struct DispatchUpscale {
    header: Header,
    list: *mut c_void,
    resources: [Resource; 7],
    jitter: [f32; 2],
    motion_scale: [f32; 2],
    render_size: [u32; 2],
    upscale_size: [u32; 2],
    enable_sharpening: u8,
    sharpness: f32,
    frame_time_delta: f32,
    pre_exposure: f32,
    reset: u8,
    camera_near: f32,
    camera_far: f32,
    camera_fov_angle_vertical: f32,
    view_space_to_meters_factor: f32,
    flags: u32,
}

const _: () = assert!(size_of::<CreateUpscale>() == 0x30);
const _: () = assert!(size_of::<Resource>() == 0x30);
const _: () = assert!(size_of::<DispatchUpscale>() == 0x1b0);

type Context = *mut c_void;
type Create = unsafe extern "C" fn(context: *mut Context, desc: *mut Header, memory: *const c_void) -> u32;
type Destroy = unsafe extern "C" fn(context: *mut Context, memory: *const c_void) -> u32;
type Call = unsafe extern "C" fn(context: *mut Context, desc: *mut Header) -> u32;

struct Provider {
    _library: Library,
    create: Create,
    destroy: Destroy,
    query: Call,
    dispatch: Call,
}

// SAFETY: the provider's functions are free-threaded; its contexts are used
// under [`CONTEXTS`]'s lock.
unsafe impl Send for Provider {}
// SAFETY: as above.
unsafe impl Sync for Provider {}

/// A context of ours for one of the title's, with the descriptions it was
/// made from (FidelityFX wants them alive until it is destroyed).
struct Ours {
    context: Box<Context>,
    _create: Box<CreateUpscale>,
    _backend: Box<CreateBackend>,
    flags: u32,
    max_render: [u32; 2],
    max_output: [u32; 2],
}

// SAFETY: used under the lock, by one thread at a time.
unsafe impl Send for Ours {}

static CONTEXTS: Mutex<Option<HashMap<usize, Ours>>> = Mutex::new(None);
static GIVEN_UP: AtomicBool = AtomicBool::new(false);
static FAILED_IN_A_ROW: AtomicU32 = AtomicU32::new(0);
static RECORDED: AtomicU64 = AtomicU64::new(0);

/// `VICTORY_FSR_UPSCALE=1`.
fn asked() -> bool {
    std::env::var("VICTORY_FSR_UPSCALE").is_ok_and(|v| v.trim() == "1")
}

/// `VICTORY_FSR_UPSCALE_DEBUG=1`: the provider checks the inputs and says
/// what it finds in the log (slower).
fn debug_checking() -> bool {
    std::env::var("VICTORY_FSR_UPSCALE_DEBUG").is_ok_and(|v| v.trim() == "1")
}

/// The provider, loaded on first ask if the switch is on.
fn provider() -> Option<&'static Provider> {
    static PROVIDER: OnceLock<Option<Provider>> = OnceLock::new();
    PROVIDER
        .get_or_init(|| {
            if !asked() {
                return None;
            }
            let dir = super::dir_from_env();
            match load(&dir) {
                Ok(p) => {
                    tracing::info!(folder = %dir.display(), "FSR upscaling: AMD's upscaler of the PC loaded (signature valid); it takes the title's upscalings");
                    Some(p)
                }
                Err(why) => {
                    tracing::warn!(folder = %dir.display(), "FSR upscaling: {why}; the title's own upscaling runs");
                    None
                }
            }
        })
        .as_ref()
}

fn load(dir: &std::path::Path) -> Result<Provider, String> {
    use windows_sys::Win32::System::LibraryLoader::{
        GetProcAddress, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
    };
    let path = dir.join(DLL);
    if !path.is_file() {
        return Err(format!("{} is missing", path.display()));
    }
    super::super::verify_signature(&path)?;
    let file = super::super::wide(&path);
    // Its own folder and System32 only, never the current folder.
    // SAFETY: a NUL-terminated full path.
    let module =
        unsafe { LoadLibraryExW(file.as_ptr(), std::ptr::null_mut(), LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32) };
    if module.is_null() {
        return Err(format!("{DLL} did not load ({})", std::io::Error::last_os_error()));
    }
    let library = Library(module);
    let find = |name: &CStr| {
        // SAFETY: a loaded module and a NUL-terminated name.
        unsafe { GetProcAddress(module, name.as_ptr().cast()) }
            .map(|f| f as *const c_void)
            .ok_or_else(|| format!("{DLL} has no {}", name.to_string_lossy()))
    };
    macro_rules! get {
        ($name:literal, $t:ty) => {
            // SAFETY: the export of that name has the API's signature.
            unsafe { std::mem::transmute::<*const c_void, $t>(find($name)?) }
        };
    }
    Ok(Provider {
        create: get!(c"ffxCreateContext", Create),
        destroy: get!(c"ffxDestroyContext", Destroy),
        query: get!(c"ffxQuery", Call),
        dispatch: get!(c"ffxDispatch", Call),
        _library: library,
    })
}

/// Whether the title's upscalings go to the PC's FSR (the switch is on, the
/// DLL loaded, and it has not been given up).
pub(crate) fn taking() -> bool {
    provider().is_some() && !GIVEN_UP.load(Relaxed)
}

/// What the provider says, in the log (only with debug checking, for the
/// most part).
unsafe extern "C" fn message(kind: u32, text: *const u16) {
    if text.is_null() {
        return;
    }
    // SAFETY: a NUL-terminated wide string the provider keeps for the call.
    let len = (0..).take_while(|&i| unsafe { *text.add(i) } != 0).count();
    // SAFETY: as above, `len` units long.
    let text = String::from_utf16_lossy(unsafe { std::slice::from_raw_parts(text, len) });
    static SAID: AtomicU64 = AtomicU64::new(0);
    if SAID.fetch_add(1, Relaxed) < 200 {
        tracing::warn!(kind, "FSR upscaling, the provider says: {}", text.trim_end());
    }
}

/// The upscaling `up` asked for on the title's thread: recorded at this
/// place of the title's list with the PC's FSR (then the title's own must
/// not run), or the reason it is not.
pub(crate) fn upscale(up: &Upscale) -> Taken {
    if !taking() {
        return Taken::No("the PC's FSR upscaler is not loaded, or was given up");
    }
    if [COLOUR, DEPTH, MOTION, OUTPUT].iter().any(|&i| up.resources[i].0.is_null()) {
        return Taken::No("a required texture (colour, depth, motion vectors, output) is missing");
    }
    if up.camera.render.contains(&0) || up.camera.output.contains(&0) {
        return Taken::No("an empty render or output size");
    }
    if let Err(why) = super::super::validate(up) {
        return Taken::No(why);
    }
    let up = *up;
    let asked = crate::list::external(up.list, Box::new(move |host| evaluate(host, &up)));
    if !asked {
        return Taken::No("the title's list records nowhere (no host list)");
    }
    Taken::Fsr
}

/// The PC's FSR in place of the title's upscaling, recorded into `host`
/// (where the title's list is now). Whether it recorded anything (if not,
/// the output keeps what it had this frame).
fn evaluate(host: &crate::host::HostList, up: &Upscale) -> bool {
    let fail = |why: &str| {
        let n = FAILED_IN_A_ROW.fetch_add(1, Relaxed) + 1;
        static SAID: AtomicU64 = AtomicU64::new(0);
        if SAID.fetch_add(1, Relaxed) < 20 {
            tracing::warn!(in_a_row = n, "FSR upscaling: not recorded: {why} (the output keeps what it had)");
        }
        if n >= GIVE_UP && !GIVEN_UP.swap(true, Relaxed) {
            tracing::error!("FSR upscaling: {n} upscalings in a row did not record; the title's own upscaling runs from now on");
        }
        false
    };
    let Some(provider) = provider() else { return fail("no provider") };
    let Some(device) = crate::host::host().map(|h| h.device.clone()) else { return fail("no host device") };
    let camera = up.camera;
    // The textures as a compute shader's inputs would be (aliased views,
    // uploads of title-written textures, depth twins), in the states the
    // provider is told. Colour, depth, motion vectors and output must be
    // there; the others are left out if they cannot be.
    let mut resources = [Resource::NONE; 7];
    let mut held = Vec::new();
    for i in [COLOUR, DEPTH, MOTION, EXPOSURE, REACTIVE, TRANSPARENCY, OUTPUT] {
        let (resource, state) = up.resources[i];
        if resource.is_null() || (i == EXPOSURE && camera.flags & plan::FFX_AUTO_EXPOSURE != 0) {
            continue;
        }
        let needed = matches!(i, COLOUR | DEPTH | MOTION | OUTPUT);
        if i != OUTPUT && crate::external::prepare_input(host, resource).is_none() {
            if needed {
                return fail("an input could not be prepared");
            }
            continue;
        }
        let wanted = if i == OUTPUT { plan::output_state(state) } else { plan::input_state(state) };
        let Some((texture, legal)) = crate::external::host_texture(host, resource, wanted) else {
            if needed {
                return fail("a texture has no host copy");
            }
            continue;
        };
        if legal != wanted {
            if needed {
                return fail("a texture cannot be in the state the upscaler needs");
            }
            continue;
        }
        resources[i] = Resource::texture(&texture, legal);
        held.push(texture);
    }
    let mut contexts = CONTEXTS.lock().unwrap_or_else(|e| e.into_inner());
    let contexts = contexts.get_or_insert_with(HashMap::new);
    if !contexts.contains_key(&up.context) {
        match make(provider, &device, up) {
            Ok(ours) => {
                contexts.insert(up.context, ours);
            }
            Err(why) => return fail(&why),
        }
    }
    let ours = contexts.get_mut(&up.context).expect("made above");
    let mut dispatch = DispatchUpscale {
        header: Header::new(DISPATCH_UPSCALE),
        list: host.list.as_raw(),
        resources,
        jitter: camera.jitter,
        motion_scale: camera.motion_scale,
        render_size: camera.render,
        upscale_size: camera.output,
        enable_sharpening: u8::from(up.sharpening.is_some()),
        sharpness: up.sharpening.unwrap_or(0.0),
        frame_time_delta: up.frame_ms,
        pre_exposure: if up.pre_exposure > 0.0 { up.pre_exposure } else { 1.0 },
        reset: u8::from(camera.reset),
        camera_near: camera.near,
        camera_far: camera.far,
        camera_fov_angle_vertical: camera.fov_y,
        view_space_to_meters_factor: up.meters,
        flags: up.dispatch_flags,
    };
    // SAFETY: our context, a filled description of host objects that live
    // through the call, and the open host list.
    let code = unsafe { (provider.dispatch)(&mut *ours.context, &mut dispatch.header) };
    if code != OK {
        return fail(&format!("the provider refused the dispatch (code {code})"));
    }
    crate::external::output_written(up.resources[OUTPUT].0);
    FAILED_IN_A_ROW.store(0, Relaxed);
    let n = RECORDED.fetch_add(1, Relaxed) + 1;
    if n == 1 || (n.is_power_of_two() && n >= 1024) {
        tracing::info!(
            recorded = n,
            render = ?camera.render,
            output = ?camera.output,
            max_render = ?ours.max_render,
            max_output = ?ours.max_output,
            create_flags = format_args!("{:#x}", ours.flags),
            dispatch_flags = format_args!("{:#x}", up.dispatch_flags),
            jitter = ?camera.jitter,
            motion_vector_scale = ?camera.motion_scale,
            near = camera.near,
            far = camera.far,
            fov = camera.fov_y,
            pre_exposure = up.pre_exposure,
            frame_ms = up.frame_ms,
            sharpening = ?up.sharpening,
            formats = ?resources.iter().map(|r| r.description.format).collect::<Vec<_>>(),
            sizes = ?resources.iter().map(|r| [r.description.width, r.description.height]).collect::<Vec<_>>(),
            "FSR upscaling: recorded in place of the title's FidelityFX"
        );
    }
    drop(held);
    true
}

/// A context of ours for the title's `up.context`, on `device`, made as the
/// title made its own (flags and largest sizes).
fn make(provider: &Provider, device: &windows::Win32::Graphics::Direct3D12::ID3D12Device, up: &Upscale) -> Result<Ours, String> {
    let flags = up.camera.flags | if debug_checking() { DEBUG_CHECKING } else { 0 };
    // At least what this dispatch needs, if the title said less.
    let max_render = [up.max_render[0].max(up.camera.render[0]), up.max_render[1].max(up.camera.render[1])];
    let max_output = [up.max_output[0].max(up.camera.output[0]), up.max_output[1].max(up.camera.output[1])];
    let mut backend = Box::new(CreateBackend { header: Header::new(CREATE_BACKEND_DX12), device: device.as_raw() });
    let mut create = Box::new(CreateUpscale {
        header: Header::new(CREATE_UPSCALE),
        flags,
        max_render,
        max_output,
        message: Some(message),
    });
    create.header.next = &raw mut backend.header;
    let mut context: Box<Context> = Box::new(std::ptr::null_mut());
    // SAFETY: a PC description chain that lives as long as the context.
    let code = unsafe { (provider.create)(&mut *context, &mut create.header, std::ptr::null()) };
    if code != OK || context.is_null() {
        return Err(format!(
            "the provider made no upscaler (code {code}) for flags {flags:#x}, render up to {max_render:?}, output up to {max_output:?}"
        ));
    }
    let mut version = ProviderVersion { header: Header::new(QUERY_PROVIDER_VERSION), id: 0, name: std::ptr::null() };
    // SAFETY: a provider query on the context just made.
    let asked = unsafe { (provider.query)(&mut *context, &mut version.header) };
    let name = (asked == OK && !version.name.is_null())
        // SAFETY: a NUL-terminated name the DLL keeps.
        .then(|| unsafe { CStr::from_ptr(version.name) }.to_string_lossy().into_owned());
    tracing::info!(
        title_context = format_args!("{:#x}", up.context),
        provider = name.as_deref().unwrap_or("?"),
        id = format_args!("{:#x}", version.id),
        flags = format_args!("{flags:#x}"),
        ?max_render,
        ?max_output,
        "FSR upscaling: a context of ours made for the title's"
    );
    Ok(Ours { context, _create: create, _backend: backend, flags, max_render, max_output })
}

/// The title's upscaler `context` is destroyed: ours for it goes once the
/// submitted work has run.
pub(crate) fn destroyed(context: usize) {
    let Some(provider) = provider() else { return };
    let ours = CONTEXTS.lock().unwrap_or_else(|e| e.into_inner()).as_mut().and_then(|c| c.remove(&context));
    let Some(mut ours) = ours else { return };
    crate::external::finish_submitted();
    // SAFETY: our context, with nothing in flight that names it.
    let code = unsafe { (provider.destroy)(&mut *ours.context, std::ptr::null()) };
    tracing::info!(title_context = format_args!("{context:#x}"), code, "FSR upscaling: the title's upscaler was destroyed, and ours with it");
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::mem::offset_of;

    #[test]
    fn descriptions_lay_out_as_the_sdk() {
        assert_eq!(offset_of!(CreateUpscale, flags), 0x10);
        assert_eq!(offset_of!(CreateUpscale, max_output), 0x1c);
        assert_eq!(offset_of!(CreateUpscale, message), 0x28);
        assert_eq!(offset_of!(DispatchUpscale, list), 0x10);
        assert_eq!(offset_of!(DispatchUpscale, resources), 0x18);
        assert_eq!(offset_of!(DispatchUpscale, jitter), 0x168);
        assert_eq!(offset_of!(DispatchUpscale, render_size), 0x178);
        assert_eq!(offset_of!(DispatchUpscale, upscale_size), 0x180);
        assert_eq!(offset_of!(DispatchUpscale, enable_sharpening), 0x188);
        assert_eq!(offset_of!(DispatchUpscale, sharpness), 0x18c);
        assert_eq!(offset_of!(DispatchUpscale, frame_time_delta), 0x190);
        assert_eq!(offset_of!(DispatchUpscale, reset), 0x198);
        assert_eq!(offset_of!(DispatchUpscale, camera_near), 0x19c);
        assert_eq!(offset_of!(DispatchUpscale, view_space_to_meters_factor), 0x1a8);
        assert_eq!(offset_of!(DispatchUpscale, flags), 0x1ac);
    }
}
