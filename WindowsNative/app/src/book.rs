//! One worker owns the document. Rapid page turns coalesce before rendering.
use std::sync::mpsc::{channel, Receiver, Sender};
use windows::{
    core::{Result, HSTRING},
    Data::Pdf::*,
    Graphics::Imaging::*,
    Storage::{StorageFile, Streams::InMemoryRandomAccessStream},
    Win32::{Foundation::HWND, System::WinRT::*},
};
pub const UPDATED: u32 = crate::win::WM_APP_EVENT + 3;
pub struct Page {
    pub number: u32,
    pub count: u32,
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}
pub struct Reader {
    pub path: String,
    pub requested: u32,
    pub count: u32,
    pub status: String,
    requests: Sender<u32>,
    pub pages: Receiver<Option<Page>>,
}
impl Reader {
    pub fn open(h: HWND, path: String, requested: u32) -> Self {
        let (requests, rx) = channel::<u32>();
        let (tx, pages) = channel();
        let handle = h.0 as usize;
        let file = path.clone();
        std::thread::spawn(move || {
            let notify = |page| {
                if tx.send(page).is_ok() {
                    crate::win::post(HWND(handle as _), UPDATED, 0, 0)
                }
            };
            let run = || -> Result<()> {
                let file = StorageFile::GetFileFromPathAsync(&HSTRING::from(&file))?.join()?;
                let doc = PdfDocument::LoadFromFileAsync(&file)?.join()?;
                let count = doc.PageCount()?;
                while let Ok(n) = rx.recv() {
                    let number = rx.try_iter().last().unwrap_or(n).clamp(1, count.max(1));
                    notify(render(&doc, number, count).ok());
                }
                Ok(())
            };
            unsafe {
                if RoInitialize(RO_INIT_MULTITHREADED).is_err() {
                    notify(None);
                    return;
                }
            }
            if run().is_err() {
                notify(None)
            }
            unsafe { RoUninitialize() }
            crate::trace("PDF worker closed");
        });
        let _ = requests.send(requested);
        Self {
            path,
            requested,
            count: 0,
            status: "Opening PDF…".into(),
            requests,
            pages,
        }
    }
    pub fn turn(&mut self, delta: i32) {
        if self.count == 0 {
            return;
        }
        let n = self
            .requested
            .saturating_add_signed(delta)
            .clamp(1, self.count);
        if n != self.requested {
            self.requested = n;
            let _ = self.requests.send(n);
        }
    }
}
fn render(doc: &PdfDocument, number: u32, count: u32) -> Result<Page> {
    let page = doc.GetPage(number - 1)?;
    let size = page.Size()?;
    let options = PdfPageRenderOptions::new()?;
    let scale = (1800. / size.Width.max(size.Height).max(1.)).min(4.);
    options.SetDestinationWidth(((size.Width * scale) as u32).clamp(1, 1800))?;
    options.SetDestinationHeight(((size.Height * scale) as u32).clamp(1, 1800))?;
    let stream = InMemoryRandomAccessStream::new()?;
    page.RenderWithOptionsToStreamAsync(&stream, &options)?
        .join()?;
    page.Close()?;
    stream.Seek(0)?;
    let decoder = BitmapDecoder::CreateAsync(&stream)?.join()?;
    let pixels = decoder
        .GetPixelDataTransformedAsync(
            BitmapPixelFormat::Bgra8,
            BitmapAlphaMode::Premultiplied,
            &BitmapTransform::new()?,
            ExifOrientationMode::IgnoreExifOrientation,
            ColorManagementMode::DoNotColorManage,
        )?
        .join()?
        .DetachPixelData()?
        .to_vec();
    Ok(Page {
        number,
        count,
        width: decoder.PixelWidth()?,
        height: decoder.PixelHeight()?,
        pixels,
    })
}
