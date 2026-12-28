// Minimal single-use C bridge to RustCrypto's SPAKE2 implementation.
use spake2::{Ed25519Group, Identity, Password, Spake2};
type State = Spake2<Ed25519Group>;

// Safety: code holds 4 ASCII digits. msg is writable for 33 bytes.
#[no_mangle]
pub unsafe extern "C" fn pt_pair_begin(sender: bool, code: *const [u8;4], msg: *mut [u8;33]) -> *mut State {
    if code.is_null() || msg.is_null() || !(*code).iter().all(u8::is_ascii_digit) {
        return std::ptr::null_mut();
    }
    let pin = Password::new(&*code);
    let a = Identity::new(b"Pairtone/3/send");
    let b = Identity::new(b"Pairtone/3/receive");
    let begin = if sender { State::start_a } else { State::start_b };
    let (state, hello) = begin(&pin, &a, &b);
    (*msg).copy_from_slice(&hello);
    Box::into_raw(Box::new(state))
}

// Safety: consume a live handle exactly once via finish or cancel.
#[no_mangle]
pub unsafe extern "C" fn pt_pair_finish(handle: *mut State, peer: *const [u8;33], key: *mut [u8;32]) -> bool {
    if handle.is_null() { return false; }
    let state = Box::from_raw(handle);
    if peer.is_null() || key.is_null() { return false; }
    match state.finish(&*peer) {
        Ok(secret) if secret.len() == 32 => {
            (*key).copy_from_slice(&secret);
            true
        }
        _ => false,
    }
}

#[no_mangle]
pub unsafe extern "C" fn pt_pair_cancel(handle: *mut State) {
    if !handle.is_null() { drop(Box::from_raw(handle)); }
}
