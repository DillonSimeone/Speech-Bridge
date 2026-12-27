//! Pure-Rust build script that generates the cyber-waveform `.ico` and embeds it
//! into the Windows PE `.rsrc` section via a COFF object (no windres/rc.exe needed).

use std::env;
use std::fs::File;
use std::io::Write;
use std::path::PathBuf;

#[path = "src/icon_gen.rs"]
mod icon_gen;

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=src/icon_gen.rs");

    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }

    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    let obj_path = out_dir.join("icon_rsrc.obj");

    let sizes = [16u32, 32u32, 48u32];
    let dibs: Vec<Vec<u8>> = sizes.iter().map(|&s| build_icon_dib(s)).collect();
    let grp = build_group_icon(&sizes, &dibs);

    let coff = build_rsrc_coff(&dibs, &grp);
    let mut f = File::create(&obj_path).unwrap();
    f.write_all(&coff).unwrap();

    println!("cargo:rustc-link-arg={}", obj_path.display());
}

fn build_icon_dib(size: u32) -> Vec<u8> {
    let w = size as usize;
    let h = size as usize;

    let mut dib = Vec::with_capacity(40 + w * h * 4 + ((w + 31) / 32 * 4) * h);
    dib.extend_from_slice(&40u32.to_le_bytes()); // biSize
    dib.extend_from_slice(&(size as i32).to_le_bytes()); // biWidth
    dib.extend_from_slice(&((size * 2) as i32).to_le_bytes()); // biHeight (XOR + AND)
    dib.extend_from_slice(&1u16.to_le_bytes()); // biPlanes
    dib.extend_from_slice(&32u16.to_le_bytes()); // biBitCount
    dib.extend_from_slice(&0u32.to_le_bytes()); // biCompression (BI_RGB)
    dib.extend_from_slice(&((w * h * 4) as u32).to_le_bytes()); // biSizeImage
    dib.extend_from_slice(&0i32.to_le_bytes());
    dib.extend_from_slice(&0i32.to_le_bytes());
    dib.extend_from_slice(&0u32.to_le_bytes());
    dib.extend_from_slice(&0u32.to_le_bytes());

    dib.extend_from_slice(&icon_gen::generate_icon_bgra(size, true));

    let mask_stride = ((w + 31) / 32) * 4;
    dib.resize(dib.len() + mask_stride * h, 0);
    dib
}

fn build_group_icon(sizes: &[u32], dibs: &[Vec<u8>]) -> Vec<u8> {
    let mut grp = Vec::with_capacity(6 + sizes.len() * 14);
    grp.extend_from_slice(&0u16.to_le_bytes()); // idReserved
    grp.extend_from_slice(&1u16.to_le_bytes()); // idType (1 = icon)
    grp.extend_from_slice(&(sizes.len() as u16).to_le_bytes()); // idCount
    for (i, (&sz, dib)) in sizes.iter().zip(dibs.iter()).enumerate() {
        grp.push(sz as u8);
        grp.push(sz as u8);
        grp.push(0);
        grp.push(0);
        grp.extend_from_slice(&1u16.to_le_bytes()); // wPlanes
        grp.extend_from_slice(&32u16.to_le_bytes()); // wBitCount
        grp.extend_from_slice(&(dib.len() as u32).to_le_bytes());
        grp.extend_from_slice(&((i + 1) as u16).to_le_bytes()); // nID
    }
    grp
}

fn push_dir(buf: &mut Vec<u8>, entries: &[(u32, u32)]) {
    buf.extend_from_slice(&0u32.to_le_bytes());
    buf.extend_from_slice(&0u32.to_le_bytes());
    buf.extend_from_slice(&0u16.to_le_bytes());
    buf.extend_from_slice(&0u16.to_le_bytes());
    buf.extend_from_slice(&0u16.to_le_bytes());
    buf.extend_from_slice(&(entries.len() as u16).to_le_bytes());
    for &(id, offset) in entries {
        buf.extend_from_slice(&id.to_le_bytes());
        buf.extend_from_slice(&offset.to_le_bytes());
    }
}

fn build_rsrc_coff(dibs: &[Vec<u8>], grp: &[u8]) -> Vec<u8> {
    let n_icons = dibs.len();
    let mut rsrc = Vec::new();

    let off_type_icon = 32u32;
    let off_type_grp = off_type_icon + 16 + (n_icons as u32) * 8;
    let off_lang_dirs = off_type_grp + 24;
    let off_data_entries = off_lang_dirs + ((n_icons as u32) + 1) * 24;
    let mut off_raw = off_data_entries + ((n_icons as u32) + 1) * 16;

    push_dir(
        &mut rsrc,
        &[
            (3, 0x8000_0000 | off_type_icon),
            (14, 0x8000_0000 | off_type_grp),
        ],
    );

    let mut icon_entries = Vec::with_capacity(n_icons);
    for i in 0..n_icons {
        icon_entries.push(((i + 1) as u32, 0x8000_0000 | (off_lang_dirs + (i as u32) * 24)));
    }
    push_dir(&mut rsrc, &icon_entries);

    push_dir(
        &mut rsrc,
        &[(1, 0x8000_0000 | (off_lang_dirs + (n_icons as u32) * 24))],
    );

    for i in 0..=n_icons {
        push_dir(
            &mut rsrc,
            &[(0x0409, off_data_entries + (i as u32) * 16)],
        );
    }

    let mut reloc_offsets = Vec::with_capacity(n_icons + 1);
    let mut raw_blocks: Vec<&[u8]> = Vec::with_capacity(n_icons + 1);
    for dib in dibs {
        raw_blocks.push(dib);
    }
    raw_blocks.push(grp);

    for block in &raw_blocks {
        while off_raw % 4 != 0 {
            off_raw += 1;
        }
        reloc_offsets.push(rsrc.len() as u32);
        rsrc.extend_from_slice(&off_raw.to_le_bytes());
        rsrc.extend_from_slice(&(block.len() as u32).to_le_bytes());
        rsrc.extend_from_slice(&0u32.to_le_bytes());
        rsrc.extend_from_slice(&0u32.to_le_bytes());
        off_raw += block.len() as u32;
    }

    for block in &raw_blocks {
        while rsrc.len() % 4 != 0 {
            rsrc.push(0);
        }
        rsrc.extend_from_slice(block);
    }
    while rsrc.len() % 4 != 0 {
        rsrc.push(0);
    }

    let ptr_raw = 20u32 + 40u32;
    let ptr_relocs = ptr_raw + rsrc.len() as u32;
    let ptr_syms = ptr_relocs + (reloc_offsets.len() as u32) * 10;

    let mut coff = Vec::with_capacity(ptr_syms as usize + 18 + 4);
    coff.extend_from_slice(&0x8664u16.to_le_bytes()); // IMAGE_FILE_MACHINE_AMD64
    coff.extend_from_slice(&1u16.to_le_bytes());
    coff.extend_from_slice(&0u32.to_le_bytes());
    coff.extend_from_slice(&ptr_syms.to_le_bytes());
    coff.extend_from_slice(&1u32.to_le_bytes());
    coff.extend_from_slice(&0u16.to_le_bytes());
    coff.extend_from_slice(&0u16.to_le_bytes());

    coff.extend_from_slice(b".rsrc\0\0\0");
    coff.extend_from_slice(&0u32.to_le_bytes());
    coff.extend_from_slice(&0u32.to_le_bytes());
    coff.extend_from_slice(&(rsrc.len() as u32).to_le_bytes());
    coff.extend_from_slice(&ptr_raw.to_le_bytes());
    coff.extend_from_slice(&ptr_relocs.to_le_bytes());
    coff.extend_from_slice(&0u32.to_le_bytes());
    coff.extend_from_slice(&(reloc_offsets.len() as u16).to_le_bytes());
    coff.extend_from_slice(&0u16.to_le_bytes());
    coff.extend_from_slice(&0x4000_0040u32.to_le_bytes());

    coff.extend_from_slice(&rsrc);

    for r_off in reloc_offsets {
        coff.extend_from_slice(&r_off.to_le_bytes());
        coff.extend_from_slice(&0u32.to_le_bytes());
        coff.extend_from_slice(&0x0003u16.to_le_bytes()); // IMAGE_REL_AMD64_ADDR32NB
    }

    coff.extend_from_slice(b".rsrc\0\0\0");
    coff.extend_from_slice(&0u32.to_le_bytes());
    coff.extend_from_slice(&1i16.to_le_bytes());
    coff.extend_from_slice(&0u16.to_le_bytes());
    coff.push(3);
    coff.push(0);

    coff.extend_from_slice(&4u32.to_le_bytes());

    coff
}
