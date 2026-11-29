//! Read or set the battery charge limit (the BCLM key) on Intel Mac SMCs.
//!
//! Talks to the SMC over its I/O ports (via /dev/port) with the same protocol
//! as the kernel's drivers/hwmon/applesmc.c. Nothing serializes this against
//! the applesmc driver, so it refuses to run while applesmc is loaded. The SMC
//! keeps BCLM across power cycles until an SMC reset.
//!
//! ```text
//! smc-charge-limit            print the current limit
//! smc-charge-limit PERCENT    set the limit if it differs
//! ```

use std::{
    fs::{self, File, OpenOptions},
    ops::RangeInclusive,
    os::unix::fs::FileExt,
    path::Path,
    process::ExitCode,
    thread,
    time::Duration,
};

// https://github.com/torvalds/linux/blob/v6.18/drivers/hwmon/applesmc.c#L37-L42
/// Key names, lengths and values go through here.
const DATA_PORT: u16 = 0x300;
/// Commands are written here. Reading it returns the status bits.
const CMD_PORT: u16 = 0x304;

// https://github.com/torvalds/linux/blob/v6.18/drivers/hwmon/applesmc.c#L46-L49
/// The SMC has a byte ready on the data port.
const STATUS_AWAITING_DATA: u8 = 0x01;
/// The SMC will ignore input until this clears.
const STATUS_IB_CLOSED: u8 = 0x02;
/// A command is in progress.
const STATUS_BUSY: u8 = 0x04;

// https://github.com/torvalds/linux/blob/v6.18/drivers/hwmon/applesmc.c#L51-L52
/// Poll interval. `wait_status` waits this long for the first 11 polls, then
/// doubles the wait on each poll after that.
const MIN_WAIT_US: u64 = 8;

// https://github.com/torvalds/linux/blob/v6.18/drivers/hwmon/applesmc.c#L54-L57
/// Read a key's value.
const READ_CMD: u8 = 0x10;
/// Write a key's value.
const WRITE_CMD: u8 = 0x11;
/// Read a key's length, type and flags.
const GET_KEY_TYPE_CMD: u8 = 0x13;

/// Battery Charge Level Max, a read-write ui8 percentage.
/// <https://github.com/c---/applesmc-next/blob/0735046d5f982c45d696347d49ba454b4cbb323e/applesmc/applesmc.c#L86>
const KEY: [u8; 4] = *b"BCLM";

/// Same bounds as macbook-charge-limit. applesmc-next allows down to 10.
/// Keep in sync with `percent` in modules/battery-charge-limit.nix.
/// <https://github.com/jtbrough/macbook-charge-limit/blob/9bb39ab4ee03f59688cd36e3695b0a0ea8c25e2e/src/macbook-charge-limit.c#L224>
const PERCENT: RangeInclusive<u8> = 20..=100;

/// Whole read/compare/write attempts before giving up.
const ATTEMPTS: u32 = 2;

type Result<T> = std::result::Result<T, String>;

/// The SMC's I/O ports, through /dev/port. A read or write of one byte at
/// offset N is an `inb`/`outb` on port N, done by the kernel.
/// <https://github.com/torvalds/linux/blob/v6.18/drivers/char/mem.c>
struct Smc(File);

impl Smc {
    /// Opens /dev/port for reading and writing. Needs `CAP_SYS_RAWIO` (root).
    fn open() -> Result<Self> {
        let f = OpenOptions::new()
            .read(true)
            .write(true)
            .open("/dev/port")
            .map_err(|e| format!("/dev/port: {e}"))?;
        Ok(Smc(f))
    }

    /// Reads one byte from an I/O port, like x86 `in al, dx`.
    ///
    /// The kernel does the `inb` when we read one byte at offset `port`.
    fn inb(&self, port: u16) -> Result<u8> {
        let mut b = [0u8; 1];
        self.0
            .read_exact_at(&mut b, port.into())
            .map_err(|e| format!("inb {port:#x}: {e}"))?;
        Ok(b[0])
    }

    /// Writes one byte to an I/O port, like x86 `out dx, al`.
    ///
    /// The kernel does the `outb` when we write one byte at offset `port`.
    fn outb(&self, port: u16, value: u8) -> Result<()> {
        self.0
            .write_all_at(&[value], port.into())
            .map_err(|e| format!("outb {port:#x}: {e}"))
    }

    /// Polls the status port until `status & mask == val`.
    ///
    /// Backs off exponentially and gives up after at least ~130ms.
    fn wait_status(&self, val: u8, mask: u8) -> Result<()> {
        let mut us = MIN_WAIT_US;
        for i in 0..24 {
            if self.inb(CMD_PORT)? & mask == val {
                return Ok(());
            }
            thread::sleep(Duration::from_micros(us));
            if i > 9 {
                us <<= 1;
            }
        }
        Err(format!("timed out waiting for status {val:#x}/{mask:#x}"))
    }

    /// Writes one byte once the SMC is accepting input and acknowledges busy.
    fn send_byte(&self, byte: u8, port: u16) -> Result<()> {
        self.wait_status(0, STATUS_IB_CLOSED)?;
        // Separate read for BUSY after IB_CLOSED falls, as in the kernel.
        self.wait_status(STATUS_BUSY, STATUS_BUSY)?;
        self.outb(port, byte)
    }

    /// Writes a command byte to the command port once input is open.
    fn send_command(&self, cmd: u8) -> Result<()> {
        self.wait_status(0, STATUS_IB_CLOSED)?;
        self.outb(CMD_PORT, cmd)
    }

    /// If BUSY is stuck high, a read command resets the SMC state machine.
    fn sane(&self) -> Result<()> {
        if self.wait_status(0, STATUS_BUSY).is_ok() {
            return Ok(());
        }
        self.send_command(READ_CMD)?;
        self.wait_status(0, STATUS_BUSY)
    }

    /// Begins a transaction: command, 4-byte key name, then data length.
    fn start(&self, cmd: u8, key: [u8; 4], len: usize) -> Result<()> {
        let len = u8::try_from(len).map_err(|_| format!("length {len} too long"))?;
        self.sane()?;
        self.send_command(cmd)?;
        for b in key {
            self.send_byte(b, DATA_PORT)?;
        }
        self.send_byte(len, DATA_PORT)
    }

    /// Runs a read-style command for `key` and fills `buf` with the reply.
    fn read(&self, cmd: u8, key: [u8; 4], buf: &mut [u8]) -> Result<()> {
        self.start(cmd, key, buf.len())?;
        for b in buf.iter_mut() {
            let ready = STATUS_AWAITING_DATA | STATUS_BUSY;
            self.wait_status(ready, ready)?;
            *b = self.inb(DATA_PORT)?;
        }
        // Drain any extra bytes the SMC still offers. The kernel logs these too.
        let mut flushed = 0;
        for _ in 0..16 {
            thread::sleep(Duration::from_micros(MIN_WAIT_US));
            if self.inb(CMD_PORT)? & STATUS_AWAITING_DATA == 0 {
                break;
            }
            self.inb(DATA_PORT)?;
            flushed += 1;
        }
        if flushed > 0 {
            eprintln!("smc-charge-limit: flushed {flushed} extra bytes");
        }
        self.wait_status(0, STATUS_BUSY)
    }

    /// Writes `data` as the value of `key`.
    fn write(&self, key: [u8; 4], data: &[u8]) -> Result<()> {
        self.start(WRITE_CMD, key, data.len())?;
        for &b in data {
            self.send_byte(b, DATA_PORT)?;
        }
        self.wait_status(0, STATUS_BUSY)
    }

    /// Reads a 1-byte key's value.
    fn read_u8(&self, key: [u8; 4]) -> Result<u8> {
        let mut buf = [0u8; 1];
        self.read(READ_CMD, key, &mut buf)?;
        Ok(buf[0])
    }
}

/// Returns the requested percent, or `None` to just print the current value.
fn parse_args() -> Result<Option<u8>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.as_slice() {
        [] => Ok(None),
        [p] => match p.parse::<u8>() {
            Ok(n) if PERCENT.contains(&n) => Ok(Some(n)),
            _ => Err(format!(
                "PERCENT must be {}-{}",
                PERCENT.start(),
                PERCENT.end()
            )),
        },
        _ => Err("usage: smc-charge-limit [PERCENT]".into()),
    }
}

/// One read/compare/write attempt. Returns the line to print on success.
fn set(smc: &Smc, key: &str, want: u8) -> Result<String> {
    let cur = smc
        .read_u8(KEY)
        .map_err(|e| format!("{key}: read failed: {e}"))?;
    if cur == want {
        return Ok(format!("{key}={cur}"));
    }

    // Read back even if the write reported an error. The byte may have landed.
    let wrote = smc.write(KEY, &[want]);
    let now = smc
        .read_u8(KEY)
        .map_err(|e| format!("{key}: read back failed: {e}"))?;
    match wrote {
        _ if now == want => Ok(format!("{key}={now} (was {cur})")),
        Err(e) => Err(format!("{key}: write failed: {e}. Reads {now}")),
        Ok(()) => Err(format!("{key}: wrote {want} but read back {now}")),
    }
}

/// Checks it's safe to touch the SMC, then reads or sets BCLM.
///
/// Returns the line to print on success.
fn run() -> Result<String> {
    let want = parse_args()?;
    let key = String::from_utf8_lossy(&KEY);

    // Port 0x300 is only the SMC on Apple hardware.
    let vendor = fs::read_to_string("/sys/class/dmi/id/sys_vendor").unwrap_or_default();
    if vendor.trim() != "Apple Inc." {
        return Err("not an Apple machine".into());
    }
    if Path::new("/sys/module/applesmc").exists() {
        return Err("applesmc is loaded. Unload it first.".into());
    }

    let smc = Smc::open()?;

    // Key info is length, 4-byte type, flags. BCLM must be a ui8.
    let mut info = [0u8; 6];
    smc.read(GET_KEY_TYPE_CMD, KEY, &mut info)
        .map_err(|e| format!("{key}: key info read failed: {e}"))?;
    if info[0] != 1 || &info[1..5] != b"ui8 " {
        return Err(format!(
            "{key}: unexpected type len={} type={}",
            info[0],
            String::from_utf8_lossy(&info[1..5])
        ));
    }

    let Some(want) = want else {
        let cur = smc
            .read_u8(KEY)
            .map_err(|e| format!("{key}: read failed: {e}"))?;
        return Ok(format!("{key}={cur}"));
    };

    let mut err = String::new();
    for attempt in 1..=ATTEMPTS {
        match set(&smc, &key, want) {
            Ok(msg) => return Ok(msg),
            Err(e) if attempt < ATTEMPTS => eprintln!("smc-charge-limit: {e}. Retrying."),
            Err(e) => err = e,
        }
    }
    Err(err)
}

fn main() -> ExitCode {
    match run() {
        Ok(msg) => {
            println!("{msg}");
            ExitCode::SUCCESS
        }
        Err(msg) => {
            eprintln!("smc-charge-limit: {msg}");
            ExitCode::FAILURE
        }
    }
}
