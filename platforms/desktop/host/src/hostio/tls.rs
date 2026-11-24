//! Trusted roots for HTTPS and `wss://` (blitz-design.md 6.2): the system's
//! (`rustls-native-certs`), or the Mozilla set compiled in (`webpki-root-certs`) when the
//! system has none, plus the PEM file `BOINK_CA_FILE` (tests point it at their local
//! server's certificate). Loaded once, at the first TLS connection. The rustls provider
//! is `ring`.

use rustls::pki_types::{CertificateDer, pem::PemObject};
use std::sync::{Arc, OnceLock};

struct Roots {
    certs: Vec<CertificateDer<'static>>,
    /// Why `BOINK_CA_FILE` was not loaded (the first TLS use reports it).
    ca_error: Option<String>,
}

static ROOTS: OnceLock<Roots> = OnceLock::new();
static CLIENT: OnceLock<Result<Arc<rustls::ClientConfig>, String>> = OnceLock::new();

fn roots() -> &'static Roots {
    ROOTS.get_or_init(|| {
        let mut certs: Vec<CertificateDer<'static>> = rustls_native_certs::load_native_certs().certs;
        if certs.is_empty() {
            certs = webpki_root_certs::TLS_SERVER_ROOT_CERTS.iter().map(|c| c.clone().into_owned()).collect();
        }
        let mut ca_error = None;
        if let Some(path) = std::env::var_os("BOINK_CA_FILE").filter(|p| !p.is_empty()) {
            match CertificateDer::pem_file_iter(&path) {
                Ok(it) => {
                    let mut n = 0;
                    for c in it.flatten() {
                        certs.push(c);
                        n += 1;
                    }
                    if n == 0 {
                        ca_error = Some(format!("BOINK_CA_FILE {}: no certificate", path.to_string_lossy()));
                    }
                }
                Err(e) => ca_error = Some(format!("BOINK_CA_FILE {}: {e}", path.to_string_lossy())),
            }
            if let Some(m) = &ca_error {
                eprintln!("[host] {m}");
            }
        }
        Roots { certs, ca_error }
    })
}

/// The roots as ureq certificates.
pub fn ureq_roots() -> Vec<ureq::tls::Certificate<'static>> {
    roots().certs.iter().map(|c| ureq::tls::Certificate::from_der(c.as_ref()).to_owned()).collect()
}

/// A rustls client configuration for WebSockets (`wss://`).
pub fn client_config() -> Result<Arc<rustls::ClientConfig>, String> {
    CLIENT
        .get_or_init(|| {
            let r = roots();
            let mut store = rustls::RootCertStore::empty();
            let (_ok, _bad) = store.add_parsable_certificates(r.certs.iter().cloned());
            if store.is_empty() {
                return Err(r.ca_error.clone().unwrap_or_else(|| "no trusted root certificates".into()));
            }
            let provider = Arc::new(rustls::crypto::ring::default_provider());
            let cfg = rustls::ClientConfig::builder_with_provider(provider)
                .with_safe_default_protocol_versions()
                .map_err(|e| e.to_string())?
                .with_root_certificates(store)
                .with_no_client_auth();
            Ok(Arc::new(cfg))
        })
        .clone()
}
