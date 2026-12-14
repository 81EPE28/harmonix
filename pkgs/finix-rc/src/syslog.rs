//! A unit's output, relayed to syslog.

use std::ffi::CString;
use std::io::{BufRead, BufReader, Read};
use std::thread::JoinHandle;

/// `openlog` keeps the ident pointer, so one CString is leaked per job process.
pub fn open(ident: &str) {
    let Ok(ident) = CString::new(ident) else {
        return;
    };

    let ident = Box::leak(ident.into_boxed_c_str());

    unsafe {
        // LOG_CONS: before syslogd is up, messages go to the console
        libc::openlog(ident.as_ptr(), libc::LOG_CONS, libc::LOG_DAEMON);
    }
}

/// One line, at the given priority. The text is an argument to `"%s"`, never the format.
pub fn line(priority: libc::c_int, message: &str) {
    let Ok(message) = CString::new(message.replace('\0', "")) else {
        return;
    };

    unsafe {
        libc::syslog(priority, c"%s".as_ptr(), message.as_ptr());
    }
}

/// Read a stream to EOF, one message per line. The thread ends with the child.
pub fn relay<R: Read + Send + 'static>(stream: R, priority: libc::c_int) -> JoinHandle<()> {
    std::thread::spawn(move || {
        let reader = BufReader::new(stream);

        // `split`, not `lines()`, which stops at the first invalid UTF-8
        for chunk in reader.split(b'\n') {
            let Ok(chunk) = chunk else { break };
            let text = String::from_utf8_lossy(&chunk);
            let text = text.trim_end_matches('\r');

            if !text.is_empty() {
                line(priority, text);
            }
        }
    })
}
