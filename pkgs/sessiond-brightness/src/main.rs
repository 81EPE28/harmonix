// sessiond-brightness: set a backlight or LED's brightness through sessiond-backlight, which
// writes it as root for the owner of an active local session. The client reads the current and
// maximum brightness from sysfs (world-readable), works out the new value, and sends that.
//
//     sessiond-brightness DEVICE VALUE
//
// DEVICE is a name in /sys/class/backlight or /sys/class/leds. VALUE is N (raw), N% (of the
// maximum), or N%+ / N%- (relative, as brightnessctl spells it).

use std::{env, fs, path::Path, process};

use anyhow::{Context, bail};
use hyprwire::client;
use hyprwire_protocols_sessiond::client::session_backlight::v1::session_backlight_v1;
use session_backlight_v1::{session_backlight_device, session_backlight_manager};

const SOCKET_PATH: &str = "/run/sessiond/backlight.sock";

#[derive(Default)]
struct State {
    done: bool,
    error: Option<&'static str>,
}

impl hyprwire::Dispatch<session_backlight_manager::SessionBacklightManager> for State {
    fn event(
        &mut self,
        _object: &session_backlight_manager::SessionBacklightManager,
        event: <session_backlight_manager::SessionBacklightManager as hyprwire::Object>::Event<'_>,
    ) {
        if let session_backlight_manager::Event::Failed = event {
            self.error = Some("the device could not be opened");
            self.done = true;
        }
    }
}

impl hyprwire::Dispatch<session_backlight_device::SessionBacklightDevice> for State {
    fn event(
        &mut self,
        _object: &session_backlight_device::SessionBacklightDevice,
        event: <session_backlight_device::SessionBacklightDevice as hyprwire::Object>::Event<'_>,
    ) {
        match event {
            session_backlight_device::Event::Done => self.done = true,
            session_backlight_device::Event::SetBrightnessFailed => {
                self.error = Some("refused: not in an active local session, or the write failed");
                self.done = true;
            }
            _ => {}
        }
    }
}

fn read_u32(path: &Path) -> anyhow::Result<u32> {
    let text = fs::read_to_string(path).with_context(|| format!("reading {}", path.display()))?;
    text.trim()
        .parse()
        .with_context(|| format!("parsing {}", path.display()))
}

// the new brightness, clamped to 0..=max
fn target(value: &str, current: u32, max: u32) -> anyhow::Result<u32> {
    let percent = |n: &str| -> anyhow::Result<i64> {
        let n: i64 = n.parse().with_context(|| format!("bad percentage in {value:?}"))?;
        Ok(n * i64::from(max) / 100)
    };

    let new = if let Some(n) = value.strip_suffix("%+") {
        i64::from(current) + percent(n)?
    } else if let Some(n) = value.strip_suffix("%-") {
        i64::from(current) - percent(n)?
    } else if let Some(n) = value.strip_suffix('%') {
        percent(n)?
    } else {
        value
            .parse()
            .with_context(|| format!("VALUE must be N, N%, N%+ or N%-, not {value:?}"))?
    };

    Ok(u32::try_from(new.clamp(0, i64::from(max)))?)
}

fn run(device: &str, value: &str) -> anyhow::Result<()> {
    let (subsystem, dir) = ["backlight", "leds"]
        .into_iter()
        .map(|s| (s, Path::new("/sys/class").join(s).join(device)))
        .find(|(_, dir)| dir.exists())
        .with_context(|| format!("no backlight or LED named {device:?}"))?;

    let current = read_u32(&dir.join("brightness"))?;
    let max = read_u32(&dir.join("max_brightness"))?;
    let brightness = target(value, current, max)?;

    let mut state = State::default();
    let mut socket = client::Client::connect(SOCKET_PATH)
        .with_context(|| format!("connecting to {SOCKET_PATH}; is sessiond-backlight running?"))?;
    let queue = socket.new_event_queue();

    socket.add_implementation::<session_backlight_v1::SessionBacklightV1>();
    queue.wait_for_handshake(&mut state)?;

    let manager = socket.bind::<session_backlight_manager::SessionBacklightManager, _>(
        &queue, &mut state, 1,
    )?;

    let Some(object) = manager.send_get_device::<State>(subsystem, device) else {
        bail!("could not create a device object for {subsystem}/{device}");
    };
    object.send_set_brightness(brightness);

    while !state.done {
        queue.dispatch_events(&mut state, true)?;
    }

    match state.error {
        Some(error) => bail!("{subsystem}/{device}: {error}"),
        None => Ok(()),
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let [_, device, value] = args.as_slice() else {
        eprintln!("usage: sessiond-brightness DEVICE VALUE   (VALUE: N, N%, N%+ or N%-)");
        process::exit(2);
    };

    if let Err(err) = run(device, value) {
        eprintln!("sessiond-brightness: {err:#}");
        process::exit(1);
    }
}
