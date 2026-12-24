//! A video-only preview. Drop the sender when the page disappears to stop capture.
use std::sync::mpsc::{channel, sync_channel, Receiver, Sender};
use windows::{
    core::{Result, HSTRING},
    Foundation::TypedEventHandler,
    Graphics::Imaging::BitmapSize,
    Media::Capture::{Frames::*, *},
    Storage::Streams::{Buffer, DataReader},
    Win32::{Foundation::*, System::WinRT::*},
};
pub const UPDATED: u32 = crate::win::WM_APP_EVENT + 5;
pub struct Frame {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}
pub struct Mirror {
    pub frames: Receiver<Option<Frame>>,
    _stop: Sender<()>,
}
impl Mirror {
    pub fn start(h: HWND) -> Result<Self> {
        let capture = MediaCapture::new()?;
        let options = MediaCaptureInitializationSettings::new()?;
        options.SetStreamingCaptureMode(StreamingCaptureMode::Video)?;
        options.SetSharingMode(MediaCaptureSharingMode::SharedReadOnly)?;
        options.SetMemoryPreference(MediaCaptureMemoryPreference::Cpu)?;
        let init = capture.InitializeWithSettingsAsync(&options)?;
        let capture = windows::core::AgileReference::new(&capture)?;
        let (stop, done) = channel();
        let (tx, frames) = sync_channel(1);
        let handle = h.0 as usize;
        std::thread::spawn(move || {
            let notify = move || crate::win::post(HWND(handle as _), UPDATED, 0, 0);
            let run = || -> Result<()> {
                init.join()?;
                let capture = capture.resolve()?;
                if done
                    .try_recv()
                    .is_err_and(|e| e == std::sync::mpsc::TryRecvError::Disconnected)
                {
                    return Ok(());
                }
                let source = capture
                    .FrameSources()?
                    .into_iter()
                    .filter_map(|entry| entry.Value().ok())
                    .find(|s| {
                        s.Info().and_then(|i| i.SourceKind()).ok()
                            == Some(MediaFrameSourceKind::Color)
                    })
                    .ok_or_else(|| windows::core::Error::from(E_FAIL))?;
                let format = source.CurrentFormat()?.VideoFormat()?;
                let w = format.Width()?;
                let h = format.Height()?;
                let scale = (640.0 / w.max(h).max(1) as f64).min(1.);
                let size = BitmapSize {
                    Width: ((w as f64 * scale) as u32).max(1),
                    Height: ((h as f64 * scale) as u32).max(1),
                };
                let reader = capture
                    .CreateFrameReaderWithSubtypeAndSizeAsync(
                        &source,
                        &HSTRING::from("BGRA8"),
                        size,
                    )?
                    .join()?;
                let send = tx.clone();
                let token = reader.FrameArrived(&TypedEventHandler::<
                    MediaFrameReader,
                    MediaFrameArrivedEventArgs,
                >::new(move |source, _| {
                    if let Some(source) = source.as_ref() {
                        if let Ok(frame) = source.TryAcquireLatestFrame() {
                            let result = read(&frame);
                            let _ = frame.Close();
                            if send.try_send(result.ok()).is_ok() {
                                notify()
                            }
                        }
                    }
                    Ok(())
                }))?;
                if reader.StartAsync()?.join()? != MediaFrameReaderStartStatus::Success {
                    return Err(windows::core::Error::from(E_FAIL));
                }
                let _ = done.recv();
                let _ = reader.RemoveFrameArrived(token);
                let _ = reader.StopAsync()?.join();
                reader.Close()
            };
            let initialized = unsafe { RoInitialize(RO_INIT_MULTITHREADED).is_ok() };
            if (!initialized || run().is_err()) && tx.try_send(None).is_ok() {
                notify()
            }
            if initialized {
                if let Ok(device) = capture.resolve() {
                    let _ = device.Close();
                }
            }
            drop(capture);
            drop(init);
            if initialized {
                unsafe { RoUninitialize() }
            }
        });
        Ok(Self {
            frames,
            _stop: stop,
        })
    }
}
fn read(frame: &MediaFrameReference) -> Result<Frame> {
    let b = frame.VideoMediaFrame()?.SoftwareBitmap()?;
    let width = b.PixelWidth()? as u32;
    let height = b.PixelHeight()? as u32;
    if width == 0 || height == 0 || width > 640 || height > 640 {
        return Err(windows::core::Error::from(E_FAIL));
    }
    let len = width * height * 4;
    let buf = Buffer::Create(len)?;
    b.CopyToBuffer(&buf)?;
    let mut pixels = vec![0; len as usize];
    DataReader::FromBuffer(&buf)?.ReadBytes(&mut pixels)?;
    reflect(&mut pixels, width as usize);
    Ok(Frame {
        width,
        height,
        pixels,
    })
}

fn reflect(pixels: &mut [u8], width: usize) {
    for row in pixels.chunks_exact_mut(width * 4) {
        for pixel in row.chunks_exact_mut(4) {
            pixel[3] = 255
        }
        for i in 0..width / 2 {
            for c in 0..4 {
                row.swap(i * 4 + c, (width - 1 - i) * 4 + c)
            }
        }
    }
}
#[test]
fn mirrors_rows_without_reversing_channels() {
    let mut pixels = [1, 2, 3, 0, 4, 5, 6, 0, 7, 8, 9, 0, 10, 11, 12, 0];
    reflect(&mut pixels, 2);
    assert_eq!(
        pixels,
        [4, 5, 6, 255, 1, 2, 3, 255, 10, 11, 12, 255, 7, 8, 9, 255]
    );
}

impl Frame {
    // Only called on an explicit press. Never overwrite a previous capture.
    pub fn save(&self) -> std::io::Result<()> {
        use std::os::windows::ffi::OsStringExt;
        use windows::Win32::UI::Shell::{FOLDERID_Pictures, SHGetKnownFolderPath, KF_FLAG_DEFAULT};
        let folder = unsafe {
            let path = SHGetKnownFolderPath(&FOLDERID_Pictures, KF_FLAG_DEFAULT, None)?;
            let dir = std::path::PathBuf::from(std::ffi::OsString::from_wide(path.as_wide()));
            windows::Win32::System::Com::CoTaskMemFree(Some(path.0.cast()));
            dir.join("Nook")
        };
        std::fs::create_dir_all(&folder)?;
        let name = chrono::Local::now()
            .format("Nook %Y-%m-%d %H-%M-%S-%3f.png")
            .to_string();
        let mut rgb = Vec::with_capacity(self.pixels.len() / 4 * 3);
        for p in self.pixels.chunks_exact(4) {
            rgb.extend_from_slice(&[p[2], p[1], p[0]]);
        }
        let mut bytes = vec![];
        {
            let mut encoder = png::Encoder::new(&mut bytes, self.width, self.height);
            encoder.set_color(png::ColorType::Rgb);
            let mut writer = encoder.write_header()?;
            writer.write_image_data(&rgb)?;
            writer.finish()?;
        }
        use std::io::Write;
        std::fs::File::create_new(folder.join(name))?.write_all(&bytes)
    }
}
