#[cfg(not(any(target_os = "android", target_os = "ios")))]
use crate::clipboard::{update_clipboard, ClipboardSide};
use base::message_proto::*;
use hbb_common::ResultType;
use std::sync::Mutex;

lazy_static::lazy_static! {
    static ref SCREENSHOT: Mutex<Screenshot> = Default::default();
}

pub enum ScreenshotAction {
    SaveAs(String),
    CopyToClipboard,
    Discard,
    // NERVA DESK: guardar en el archivo y además copiar al portapapeles ("3:<ruta>")
    SaveAndCopy(String),
}

impl Default for ScreenshotAction {
    fn default() -> Self {
        Self::Discard
    }
}

impl From<&str> for ScreenshotAction {
    fn from(value: &str) -> Self {
        match value.chars().next() {
            Some('0') => {
                if let Some((pos, _)) = value.char_indices().nth(2) {
                    let substring = &value[pos..];
                    Self::SaveAs(substring.to_string())
                } else {
                    Self::default()
                }
            }
            Some('3') => {
                if let Some((pos, _)) = value.char_indices().nth(2) {
                    Self::SaveAndCopy(value[pos..].to_string())
                } else {
                    Self::default()
                }
            }
            Some('1') => Self::CopyToClipboard,
            Some('2') => Self::default(),
            _ => Self::default(),
        }
    }
}

impl Into<String> for ScreenshotAction {
    fn into(self) -> String {
        match self {
            Self::SaveAs(p) => format!("0:{p}"),
            Self::CopyToClipboard => "1".to_owned(),
            Self::Discard => "2".to_owned(),
            Self::SaveAndCopy(p) => format!("3:{p}"),
        }
    }
}

#[derive(Default)]
pub struct Screenshot {
    data: Option<bytes::Bytes>,
}

impl Screenshot {
    fn set_screenshot(&mut self, data: bytes::Bytes) {
        self.data.replace(data);
    }

    fn handle_screenshot(&mut self, action: String) -> String {
        let Some(data) = self.data.as_ref().cloned() else {
            return "No cached screenshot".to_owned();
        };
        match Self::handle_screenshot_(data, action) {
            Ok(()) => {
                self.data = None;
                "".to_owned()
            }
            Err(e) => e.to_string(),
        }
    }

    fn handle_screenshot_(data: bytes::Bytes, action: String) -> ResultType<()> {
        match ScreenshotAction::from(&action as &str) {
            ScreenshotAction::SaveAs(p) => {
                std::fs::write(p, data)?;
            }
            ScreenshotAction::CopyToClipboard => Self::copy_to_clipboard(data),
            ScreenshotAction::SaveAndCopy(p) => {
                std::fs::write(p, &data)?;
                Self::copy_to_clipboard(data);
            }
            ScreenshotAction::Discard => {}
        }
        Ok(())
    }

    fn copy_to_clipboard(data: bytes::Bytes) {
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        {
            // NERVA DESK: como imagen RGBA, así la pegan todos los programas (ver nerva_copiar_png); si no se puede
            // leer el PNG, como antes
            if nerva_copiar_png(&data).is_ok() {
                return;
            }
            let clips = vec![Clipboard {
                compress: false,
                content: data,
                format: ClipboardFormat::ImagePng.into(),
                ..Default::default()
            }];
            update_clipboard(clips, ClipboardSide::Client);
        }
        #[cfg(any(target_os = "android", target_os = "ios"))]
        let _ = data;
    }
}

pub fn set_screenshot(data: bytes::Bytes) {
    SCREENSHOT.lock().unwrap().set_screenshot(data);
}

pub fn handle_screenshot(action: String) -> String {
    // NERVA DESK: "5:<ruta>" y "6:<ruta>" son del portapapeles (chat y recorte) y no usan la captura guardada
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    if let Some(r) = nerva_portapapeles(&action) {
        return r;
    }
    SCREENSHOT.lock().unwrap().handle_screenshot(action)
}

// NERVA DESK: el portapapeles del chat y del recorte de la captura; no usan la captura guardada (las llama
// handle_screenshot con la acción "5:<ruta>" o "6:<ruta>", ver nerva_portapapeles).
#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn nerva_portapapeles(action: &str) -> Option<String> {
    if let Some(ruta) = action.strip_prefix("5:") {
        // si hay una imagen en el portapapeles, la guarda como PNG en <ruta>: "1"; si no hay, ""
        return Some(match nerva_leer_imagen(ruta) {
            Ok(true) => "1".to_owned(),
            Ok(false) => "".to_owned(),
            Err(e) => e.to_string(),
        });
    }
    if let Some(ruta) = action.strip_prefix("6:") {
        // el PNG de <ruta> al portapapeles: "" si salió bien
        return Some(match nerva_copiar_archivo(ruta) {
            Ok(()) => "".to_owned(),
            Err(e) => e.to_string(),
        });
    }
    if let Some(t) = action.strip_prefix("7:") {
        // aviso de Windows con sonido: "7:<título>\n<texto>"; "" si salió
        #[cfg(windows)]
        return Some(match nerva_aviso(t) {
            Ok(()) => "".to_owned(),
            Err(e) => e.to_string(),
        });
        #[cfg(not(windows))]
        return Some(format!("sin avisos ({})", t.len()));
    }
    None
}

// Aviso de Windows con sonido (el cartel de abajo a la derecha), para los mensajes del chat y los pedidos.
#[cfg(windows)]
const NERVA_AVISO_APP: &str = "NervaDesk.Avisos";

// El nombre y el ícono con los que aparecen los avisos (HKCU\Software\Classes\AppUserModelId\NervaDesk.Avisos).
#[cfg(windows)]
fn nerva_registrar_avisos() -> bool {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};
    let clave = format!("Software\\Classes\\AppUserModelId\\{}", NERVA_AVISO_APP);
    let Ok((k, _)) = RegKey::predef(HKEY_CURRENT_USER).create_subkey(&clave) else {
        return false;
    };
    if k.set_value("DisplayName", &"NervaDesk".to_owned()).is_err() {
        return false;
    }
    let icono = std::env::current_exe().ok().and_then(|e| {
        e.parent()
            .map(|d| d.join("data").join("flutter_assets").join("assets").join("icon.png"))
    });
    if let Some(i) = icono.filter(|p| p.exists()) {
        let _ = k.set_value("IconUri", &i.to_string_lossy().into_owned());
    }
    true
}

#[cfg(windows)]
fn nerva_aviso(t: &str) -> ResultType<()> {
    use tauri_winrt_notification::{Duration, Sound, Toast};
    let (titulo, texto) = t.split_once('\n').unwrap_or((t, ""));
    let mostrar = |app: &str| {
        Toast::new(app)
            .title(titulo)
            .text1(texto)
            .sound(Some(Sound::Default))
            .duration(Duration::Short)
            .show()
    };
    if nerva_registrar_avisos() && mostrar(NERVA_AVISO_APP).is_ok() {
        return Ok(());
    }
    mostrar(Toast::POWERSHELL_APP_ID)?;
    Ok(())
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn nerva_leer_imagen(ruta: &str) -> ResultType<bool> {
    let mut cb = arboard::Clipboard::new()?;
    let formatos = [
        arboard::ClipboardFormat::ImagePng,
        arboard::ClipboardFormat::ImageRgba,
    ];
    let mut datos = Vec::new();
    for i in 0..5 {
        match cb.get_formats(&formatos) {
            Ok(d) => {
                datos = d;
                break;
            }
            Err(arboard::Error::ClipboardOccupied) if i < 4 => {
                std::thread::sleep(std::time::Duration::from_millis(60));
            }
            Err(e) => return Err(e.into()),
        }
    }
    for d in datos {
        match d {
            arboard::ClipboardData::Image(arboard::ImageData::Png(png)) if !png.is_empty() => {
                std::fs::write(ruta, png.as_ref())?;
                return Ok(true);
            }
            arboard::ClipboardData::Image(arboard::ImageData::Rgba(rgba)) => {
                if let Some(im) = image::RgbaImage::from_raw(
                    rgba.width as u32,
                    rgba.height as u32,
                    rgba.bytes.into_owned(),
                ) {
                    im.save_with_format(ruta, image::ImageFormat::Png)?;
                    return Ok(true);
                }
            }
            _ => {}
        }
    }
    Ok(false)
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn nerva_copiar_archivo(ruta: &str) -> ResultType<()> {
    let png = std::fs::read(ruta)?;
    nerva_copiar_png(&png)
}

// Como imagen RGBA: arboard escribe PNG y además CF_DIBV5, así la pegan todos los programas (Paint, WhatsApp, Word,
// el chat de NervaDesk). Solo como PNG la pegaban pocos.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn nerva_copiar_png(png: &[u8]) -> ResultType<()> {
    let im = image::load_from_memory_with_format(png, image::ImageFormat::Png)?.to_rgba8();
    let (width, height) = im.dimensions();
    let clips = vec![Clipboard {
        compress: false,
        content: bytes::Bytes::from(im.into_raw()),
        format: ClipboardFormat::ImageRgba.into(),
        width: width as i32,
        height: height as i32,
        ..Default::default()
    }];
    update_clipboard(clips, ClipboardSide::Client);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::Screenshot;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn preserves_cached_screenshot_when_save_fails() {
        let data = bytes::Bytes::from_static(b"screenshot data");
        let mut screenshot = Screenshot {
            data: Some(data.clone()),
        };
        let unique = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let missing_parent = std::env::temp_dir()
            .join(format!("rustdesk-screenshot-missing-parent-{unique}"))
            .join("screenshot.png");
        let valid_path = std::env::temp_dir().join(format!("rustdesk-screenshot-{unique}.png"));

        let error = screenshot.handle_screenshot(format!("0:{}", missing_parent.display()));

        assert!(!error.is_empty());
        assert_eq!(screenshot.data.as_deref(), Some(data.as_ref()));
        assert_eq!(
            screenshot.handle_screenshot(format!("0:{}", valid_path.display())),
            ""
        );
        assert!(screenshot.data.is_none());
        assert_eq!(std::fs::read(&valid_path).unwrap(), data.as_ref());
        std::fs::remove_file(valid_path).unwrap();
    }
}
