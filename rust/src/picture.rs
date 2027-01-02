//! A picture as it is kept (R32.4): upright, its long edge at most 2,000 px, written anew so
//! that no place, device or other data of the original is left. Only PNG, JPEG and WebP are
//! read; the shell turns HEIC into one of them.

use std::io::{BufRead, Cursor, Seek};
use std::sync::Mutex;

use image::codecs::jpeg::JpegEncoder;
use image::metadata::Orientation;
use image::{DynamicImage, ImageDecoder, ImageEncoder, ImageFormat, ImageReader, Limits};

use crate::api::types::{PageRect, PaperProblemKind};

/// The largest picture file taken, and the most points one may have: a 48 or 50 megapixel
/// photo passes, and no more than about 200 MB is held to read one.
pub const MAX_PICTURE_BYTES: u64 = 100 * 1024 * 1024;
pub const MAX_PICTURE_PIXELS: u64 = 64_000_000;
const MAX_SIDE: u32 = 20_000;
const MAX_DECODED: u64 = 300 * 1024 * 1024;
pub const LONG_EDGE: u32 = 2_000;
const JPEG_QUALITY: u8 = 88;

/// Pictures are read one at a time, for the memory each takes.
static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

pub struct Picture {
    pub bytes: Vec<u8>,
    /// `jpg` or `png`.
    pub ext: &'static str,
}

/// How the stored pixels lie: the point `(u, v)` of what is seen is `(x, y)` of the file,
/// with `x` and `y` swapped first if `swap`, then mirrored.
#[derive(Clone, Copy)]
struct Lie {
    swap: bool,
    flip_x: bool,
    flip_y: bool,
}

const UPRIGHT: Lie = Lie {
    swap: false,
    flip_x: false,
    flip_y: false,
};

impl Lie {
    fn of(orientation: Orientation) -> Lie {
        let (swap, flip_x, flip_y) = match orientation {
            Orientation::NoTransforms => (false, false, false),
            Orientation::FlipHorizontal => (false, true, false),
            Orientation::Rotate180 => (false, true, true),
            Orientation::FlipVertical => (false, false, true),
            Orientation::Rotate90 => (true, false, true),
            Orientation::Rotate270 => (true, true, false),
            Orientation::Rotate90FlipH => (true, false, false),
            Orientation::Rotate270FlipH => (true, true, true),
        };
        Lie {
            swap,
            flip_x,
            flip_y,
        }
    }

    /// Where a point of what is seen is in the file, as fractions.
    fn point(self, u: f64, v: f64) -> (f64, f64) {
        let (x, y) = if self.swap { (v, u) } else { (u, v) };
        let flip = |on: bool, a: f64| if on { 1.0 - a } else { a };
        (flip(self.flip_x, x), flip(self.flip_y, y))
    }

    /// The same, after the learner turned it a quarter clockwise.
    fn turned(self) -> Lie {
        // Seen (u, v) is (v, 1 - u) of what was seen before.
        let Lie {
            swap,
            mut flip_x,
            mut flip_y,
        } = self;
        if swap {
            flip_x = !flip_x;
        } else {
            flip_y = !flip_y;
        }
        Lie {
            swap: !swap,
            flip_x,
            flip_y,
        }
    }

    fn apply(self, mut image: DynamicImage) -> DynamicImage {
        if self.flip_x {
            image = image.fliph();
        }
        if self.flip_y {
            image = image.flipv();
        }
        if self.swap {
            // The transpose.
            image = image.rotate90().fliph();
        }
        image
    }
}

/// A rectangle of fractions, kept inside the picture; `None` when nothing is left of it.
pub fn inside(area: PageRect) -> Option<PageRect> {
    let unit = |v: f64| {
        if v.is_finite() {
            v.clamp(0.0, 1.0)
        } else {
            0.0
        }
    };
    let (left, top) = (unit(area.left), unit(area.top));
    let width = unit(area.left + area.width) - left;
    let height = unit(area.top + area.height) - top;
    (width > 0.001 && height > 0.001).then_some(PageRect {
        left,
        top,
        width,
        height,
    })
}

/// Where a marked rectangle is after quarter turns clockwise.
pub fn turned_rect(area: PageRect, quarter_turns: u32) -> PageRect {
    (0..quarter_turns % 4).fold(area, |a, _| PageRect {
        left: 1.0 - (a.top + a.height),
        top: a.left,
        width: a.height,
        height: a.width,
    })
}

fn kind_of(e: &image::ImageError) -> PaperProblemKind {
    match e {
        image::ImageError::Limits(_) => PaperProblemKind::TooLarge,
        _ => PaperProblemKind::BadPicture,
    }
}

/// The picture to keep from the file read by `source`: turned as the file says, cut to
/// `crop` (fractions of what is seen after `quarter_turns` clockwise), made smaller, and
/// written anew. The learner's turns are never in the pixels.
pub fn keep<R: BufRead + Seek>(
    source: R,
    quarter_turns: u32,
    crop: Option<PageRect>,
) -> Result<Picture, PaperProblemKind> {
    let _one = ONE_AT_A_TIME
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let mut reader = ImageReader::new(source)
        .with_guessed_format()
        .map_err(|_| PaperProblemKind::Storage)?;
    let format = reader.format().ok_or(PaperProblemKind::NotMaterial)?;
    if !matches!(
        format,
        ImageFormat::Png | ImageFormat::Jpeg | ImageFormat::WebP
    ) {
        return Err(PaperProblemKind::NotMaterial);
    }
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_SIDE);
    limits.max_image_height = Some(MAX_SIDE);
    limits.max_alloc = Some(MAX_DECODED);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(|e| kind_of(&e))?;
    let (width, height) = decoder.dimensions();
    if u64::from(width) * u64::from(height) > MAX_PICTURE_PIXELS
        || decoder.total_bytes() > MAX_DECODED
    {
        return Err(PaperProblemKind::TooLarge);
    }
    let upright = decoder.orientation().map_or(UPRIGHT, Lie::of);
    // The turns say only where the crop, drawn on what was seen, lies in the file.
    let mut seen = upright;
    for _ in 0..quarter_turns % 4 {
        seen = seen.turned();
    }
    let mut image = DynamicImage::from_decoder(decoder).map_err(|e| kind_of(&e))?;

    // Cut before it is made smaller, so that what is kept is as sharp as it can be.
    if let Some(crop) = crop {
        let crop = inside(crop).ok_or(PaperProblemKind::BadPicture)?;
        let (x1, y1) = seen.point(crop.left, crop.top);
        let (x2, y2) = seen.point(crop.left + crop.width, crop.top + crop.height);
        let at = |v: f64, of: u32| (v * f64::from(of)).round() as u32;
        let (left, top) = (at(x1.min(x2), width), at(y1.min(y2), height));
        let w = at(x1.max(x2), width).saturating_sub(left).max(1);
        let h = at(y1.max(y2), height).saturating_sub(top).max(1);
        if (w, h) != (width, height) {
            image = image.crop_imm(left, top, w, h);
        }
    }
    // Averages the points it drops, and holds nothing else meanwhile.
    if image.width().max(image.height()) > LONG_EDGE {
        image = image.thumbnail(LONG_EDGE, LONG_EDGE);
    }
    let image = upright.apply(image);
    write(&image, format == ImageFormat::Png)
}

/// PNG for what was one or is see-through; JPEG for the rest.
fn write(image: &DynamicImage, was_png: bool) -> Result<Picture, PaperProblemKind> {
    let bad = |_| PaperProblemKind::BadPicture;
    let see_through = image.color().has_alpha();
    let grey = !image.color().has_color();
    let mut bytes = Vec::new();
    // Eight bits a colour; the encoders write pixels and nothing else.
    let plain = match (see_through, grey) {
        (true, _) => DynamicImage::ImageRgba8(image.to_rgba8()),
        (false, true) => DynamicImage::ImageLuma8(image.to_luma8()),
        (false, false) => DynamicImage::ImageRgb8(image.to_rgb8()),
    };
    let (w, h, color) = (plain.width(), plain.height(), plain.color().into());
    let ext = if was_png || see_through {
        image::codecs::png::PngEncoder::new(Cursor::new(&mut bytes))
            .write_image(plain.as_bytes(), w, h, color)
            .map_err(bad)?;
        "png"
    } else {
        JpegEncoder::new_with_quality(&mut bytes, JPEG_QUALITY)
            .write_image(plain.as_bytes(), w, h, color)
            .map_err(bad)?;
        "jpg"
    };
    Ok(Picture { bytes, ext })
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{Rgb, RgbImage};

    /// A picture whose quarters are told apart: red, green, blue, white.
    fn quarters(w: u32, h: u32) -> DynamicImage {
        DynamicImage::ImageRgb8(RgbImage::from_fn(w, h, |x, y| {
            match (x * 2 < w, y * 2 < h) {
                (true, true) => Rgb([255, 0, 0]),
                (false, true) => Rgb([0, 255, 0]),
                (true, false) => Rgb([0, 0, 255]),
                (false, false) => Rgb([255, 255, 255]),
            }
        }))
    }

    fn encoded(image: &DynamicImage, format: ImageFormat) -> Vec<u8> {
        let mut out = Cursor::new(Vec::new());
        image.write_to(&mut out, format).unwrap();
        out.into_inner()
    }

    /// `jpeg` with an EXIF block: an orientation and a place-like string.
    fn with_exif(jpeg: &[u8], orientation: u16) -> Vec<u8> {
        let mut tiff = b"MM\0*\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01".to_vec();
        tiff.extend(orientation.to_be_bytes());
        tiff.extend([0, 0, 0, 0, 0, 0]);
        tiff.extend(b"GPS-PLACE-MARK");
        let mut body = b"Exif\0\0".to_vec();
        body.extend(tiff);
        let mut out = jpeg[..2].to_vec();
        out.extend([0xFF, 0xE1]);
        out.extend(((body.len() + 2) as u16).to_be_bytes());
        out.extend(body);
        out.extend(&jpeg[2..]);
        out
    }

    fn corners(bytes: &[u8]) -> (u32, u32, String) {
        let image = image::load_from_memory(bytes).unwrap().to_rgb8();
        let (w, h) = image.dimensions();
        let name = |x: u32, y: u32| {
            let p = image.get_pixel(x, y).0.map(|c| c > 128);
            match p {
                [true, false, false] => 'r',
                [false, true, false] => 'g',
                [false, false, true] => 'b',
                [true, true, true] => 'w',
                _ => '?',
            }
        };
        let at = [
            name(w / 8, h / 8),
            name(w - 1 - w / 8, h / 8),
            name(w / 8, h - 1 - h / 8),
            name(w - 1 - w / 8, h - 1 - h / 8),
        ];
        (w, h, at.iter().collect())
    }

    fn kept(bytes: &[u8], turns: u32, crop: Option<PageRect>) -> Picture {
        keep(Cursor::new(bytes), turns, crop).unwrap()
    }

    #[test]
    fn the_orientation_is_applied_and_the_metadata_is_gone() {
        let jpeg = encoded(&quarters(64, 32), ImageFormat::Jpeg);
        // What the image library says each EXIF value shows.
        for value in 1..=8u16 {
            let source = with_exif(&jpeg, value);
            let mut expected = image::load_from_memory(&jpeg).unwrap();
            expected.apply_orientation(Orientation::from_exif(value as u8).unwrap());
            let want = corners(&encoded(&expected, ImageFormat::Png));
            let picture = kept(&source, 0, None);
            assert_eq!(corners(&picture.bytes), want, "orientation {value}");
            // The learner's turns are not in the pixels, and a crop drawn on the turned
            // picture cuts the part that was seen there.
            for turns in 1..4 {
                let got = kept(&source, turns, None);
                assert_eq!(got.bytes, picture.bytes, "orientation {value}, {turns}");
                let crop = PageRect {
                    left: 0.0,
                    top: 0.0,
                    width: 0.5,
                    height: 0.5,
                };
                let mut turned = expected.clone();
                for _ in 0..turns {
                    turned = turned.rotate90();
                }
                let seen = turned.crop_imm(0, 0, turned.width() / 2, turned.height() / 2);
                let mut cut =
                    image::load_from_memory(&kept(&source, turns, Some(crop)).bytes).unwrap();
                for _ in 0..turns {
                    cut = cut.rotate90();
                }
                assert_eq!(
                    corners(&encoded(&cut, ImageFormat::Png)),
                    corners(&encoded(&seen, ImageFormat::Png)),
                    "orientation {value}, {turns} turns"
                );
            }
            let has = |needle: &[u8]| picture.bytes.windows(needle.len()).any(|w| w == needle);
            assert!(!has(b"Exif") && !has(b"GPS-PLACE-MARK"));
        }
    }

    #[test]
    fn it_is_made_smaller_and_cut() {
        let big = encoded(&quarters(4_800, 2_400), ImageFormat::Jpeg);
        let picture = kept(&big, 0, None);
        assert_eq!((picture.ext, corners(&picture.bytes).0), ("jpg", 2_000));
        assert_eq!(corners(&picture.bytes).1, 1_000);
        // The right half of what is seen after a turn: its left is blue and red.
        let crop = PageRect {
            left: 0.5,
            top: 0.0,
            width: 0.5,
            height: 1.0,
        };
        let cut = image::load_from_memory(&kept(&big, 1, Some(crop)).bytes).unwrap();
        let cut = corners(&encoded(&cut.rotate90(), ImageFormat::Png));
        assert_eq!(cut, (500, 2_000, "rrgg".to_string()));
        // A small one keeps its size, and a PNG stays a PNG.
        let small = kept(&encoded(&quarters(40, 20), ImageFormat::Png), 0, None);
        assert_eq!(small.ext, "png");
        assert_eq!(corners(&small.bytes), (40, 20, "rgbw".to_string()));
        let webp = kept(&encoded(&quarters(40, 20), ImageFormat::WebP), 0, None);
        assert_eq!(corners(&webp.bytes).2, "rgbw");
    }

    #[test]
    fn what_is_no_picture_or_too_large_is_refused() {
        let refused = |bytes: &[u8]| keep(Cursor::new(bytes), 0, None).err();
        assert_eq!(refused(b"hello"), Some(PaperProblemKind::NotMaterial));
        assert_eq!(refused(b"GIF89a....."), Some(PaperProblemKind::NotMaterial));
        assert_eq!(
            refused(b"\x89PNG\r\n\x1a\nbroken"),
            Some(PaperProblemKind::BadPicture)
        );
        // A header alone that claims 10,000 by 10,000.
        let mut png = encoded(&quarters(2, 2), ImageFormat::Png);
        png[16..20].copy_from_slice(&10_000u32.to_be_bytes());
        png[20..24].copy_from_slice(&10_000u32.to_be_bytes());
        let mut crc = 0xFFFF_FFFFu32;
        for byte in &png[12..29] {
            crc ^= u32::from(*byte);
            for _ in 0..8 {
                crc = (crc >> 1) ^ (0xEDB8_8320 & (0u32.wrapping_sub(crc & 1)));
            }
        }
        png[29..33].copy_from_slice(&(!crc).to_be_bytes());
        assert_eq!(refused(&png), Some(PaperProblemKind::TooLarge));
    }

    #[test]
    fn marks_turn_with_the_picture() {
        let mark = PageRect {
            left: 0.1,
            top: 0.2,
            width: 0.3,
            height: 0.1,
        };
        let once = turned_rect(mark, 1);
        assert!((once.left - 0.7).abs() < 1e-9 && (once.top - 0.1).abs() < 1e-9);
        assert_eq!((once.width, once.height), (0.1, 0.3));
        let back = turned_rect(mark, 4);
        assert!((back.left - mark.left).abs() < 1e-9 && (back.top - mark.top).abs() < 1e-9);
    }
}
