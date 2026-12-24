//! Opt-in CI capture. Only the island's swap chain is read, never the desktop.
use super::*;
pub(super) unsafe fn save(g: &Gfx, source: &ID2D1Bitmap1, index: usize) -> Option<()> {
    let root = std::env::var_os("NOOK_SMOKE_DIR")?;
    if std::env::var_os("NOOK_DATA")? != root {
        return None;
    }
    let size = source.GetPixelSize();
    let props = D2D1_BITMAP_PROPERTIES1 {
        pixelFormat: source.GetPixelFormat(),
        bitmapOptions: D2D1_BITMAP_OPTIONS_CPU_READ | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
        ..Default::default()
    };
    let staging = g.dc.CreateBitmap(size, None, 0, &props).ok()?;
    staging.CopyFromBitmap(None, source, None).ok()?;
    let mut data = Vec::with_capacity((size.width * size.height * 4) as usize);
    let map = staging.Map(D2D1_MAP_OPTIONS_READ).ok()?;
    for y in 0..size.height {
        let line = std::slice::from_raw_parts(
            map.bits.add((y * map.pitch) as usize),
            size.width as usize * 4,
        );
        for p in line.chunks_exact(4) {
            let a = p[3] as u32;
            let straight = |v: u8| ((v as u32 * 255 + a / 2) / a.max(1)).min(255) as u8;
            data.extend_from_slice(&[straight(p[2]), straight(p[1]), straight(p[0]), p[3]]);
        }
    }
    staging.Unmap().ok()?;
    let mut bytes = vec![];
    {
        let mut encoder = png::Encoder::new(&mut bytes, size.width, size.height);
        encoder.set_color(png::ColorType::Rgba);
        let mut writer = encoder.write_header().ok()?;
        writer.write_image_data(&data).ok()?;
        writer.finish().ok()?;
    }
    let dir = std::path::PathBuf::from(root);
    let tmp = dir.join("frame.tmp");
    std::fs::write(&tmp, bytes).ok()?;
    std::fs::rename(tmp, dir.join(format!("frame-{index}.png"))).ok()
}
