#!/usr/bin/env python3
"""Generate a spec-compliant EDID 1.4 + CEA-861 binary restricted to 1080p60/50 8-bit SDR (HDMI 1.4, no Deep Color, no HDR, no FRL)."""

import base64
import pathlib
import struct


def encode_mfg_id(code: str) -> bytes:
    assert len(code) == 3 and code.isalpha()
    c1, c2, c3 = [ord(c.upper()) - ord('A') + 1 for c in code]
    val = (c1 << 10) | (c2 << 5) | c3
    return struct.pack(">H", val)


def make_dtd(
    pclk_10khz: int,
    h_active: int,
    h_blank: int,
    h_fp: int,
    h_sync: int,
    v_active: int,
    v_blank: int,
    v_fp: int,
    v_sync: int,
    h_mm: int = 527,
    v_mm: int = 296,
    h_pos: bool = True,
    v_pos: bool = True,
) -> bytes:
    b = bytearray(18)
    b[0] = pclk_10khz & 0xFF
    b[1] = (pclk_10khz >> 8) & 0xFF
    b[2] = h_active & 0xFF
    b[3] = h_blank & 0xFF
    b[4] = (((h_active >> 8) & 0x0F) << 4) | ((h_blank >> 8) & 0x0F)
    b[5] = v_active & 0xFF
    b[6] = v_blank & 0xFF
    b[7] = (((v_active >> 8) & 0x0F) << 4) | ((v_blank >> 8) & 0x0F)
    b[8] = h_fp & 0xFF
    b[9] = h_sync & 0xFF
    b[10] = ((v_fp & 0x0F) << 4) | (v_sync & 0x0F)
    b[11] = (
        (((h_fp >> 8) & 0x03) << 6)
        | (((h_sync >> 8) & 0x03) << 4)
        | (((v_fp >> 4) & 0x03) << 2)
        | ((v_sync >> 4) & 0x03)
    )
    b[12] = h_mm & 0xFF
    b[13] = v_mm & 0xFF
    b[14] = (((h_mm >> 8) & 0x0F) << 4) | ((v_mm >> 8) & 0x0F)
    b[15] = 0  # H border
    b[16] = 0  # V border
    # Digital separate sync: bits 4:3 = 11, bit 2 = v_pos, bit 1 = h_pos
    b[17] = 0x18 | (0x04 if v_pos else 0) | (0x02 if h_pos else 0)
    return bytes(b)


def make_range_limits(min_v: int, max_v: int, min_h: int, max_h: int, max_pclk_mhz: int) -> bytes:
    b = bytearray(18)
    b[3] = 0xFD  # Display Range Limits
    b[5] = min_v
    b[6] = max_v
    b[7] = min_h
    b[8] = max_h
    b[9] = max_pclk_mhz // 10  # in 10 MHz units
    b[10] = 0x00  # Default GTF / no secondary timing
    b[11] = 0x0A
    for i in range(12, 18):
        b[i] = 0x20
    return bytes(b)


def make_name_descriptor(name: str) -> bytes:
    b = bytearray(18)
    b[3] = 0xFC  # Display Product Name
    raw = name.encode("ascii")[:13]
    b[5 : 5 + len(raw)] = raw
    if len(raw) < 13:
        b[5 + len(raw)] = 0x0A
        for i in range(6 + len(raw), 18):
            b[i] = 0x20
    return bytes(b)


def finalize_block(block: bytearray) -> bytes:
    assert len(block) == 128
    block[127] = (256 - (sum(block[:127]) % 256)) % 256
    assert sum(block) % 256 == 0
    return bytes(block)


def build_clean_1080p_8bit_edid() -> bytes:
    # --- Block 0: Base EDID 1.4 ---
    b0 = bytearray(128)
    b0[0:8] = bytes([0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00])
    b0[8:10] = encode_mfg_id("STD")
    b0[10:12] = struct.pack("<H", 0x1080)  # Product code
    b0[12:16] = struct.pack("<I", 0x00000001)  # Serial
    b0[16] = 1  # Week 1
    b0[17] = 36  # Year 2026 (1990 + 36)
    b0[18] = 1  # EDID version 1
    b0[19] = 4  # EDID revision 4 (explicit bit-depth support)
    # Video Input Definition (EDID 1.4):
    # bit 7 = 1 (Digital), bits 6:4 = 010 (8 bits per primary color), bits 3:0 = 0010 (HDMI-a)
    b0[20] = 0xA2
    b0[21] = 53  # 53 cm width
    b0[22] = 30  # 30 cm height
    b0[23] = 120  # Gamma 2.20 ((2.20 * 100) - 100)
    # Features: RGB 4:4:4 only (bits 4:3 = 00), sRGB default=0, preferred timing in DTD1 (bit 1 = 1)
    b0[24] = 0x02
    # Standard sRGB / Rec.709 chromaticity coordinates
    b0[25:35] = bytes([0xEE, 0x91, 0xA3, 0x54, 0x4C, 0x99, 0x26, 0x0F, 0x50, 0x54])
    # Established timings: 640x480@60, 800x600@60, 1024x768@60
    b0[35] = 0x21
    b0[36] = 0x08
    b0[37] = 0x00
    # Standard Timings: unused (0x01 0x01) except 1280x720@60 (16:9 -> byte0=(1280/8)-31=129=0x81, byte1=0xC0)
    b0[38:40] = bytes([0x81, 0xC0])
    for i in range(40, 54, 2):
        b0[i] = 0x01
        b0[i + 1] = 0x01

    # Descriptor 1 (Preferred): 1920x1080 @ 60.00 Hz (CEA VIC 16, 148.50 MHz)
    b0[54:72] = make_dtd(
        pclk_10khz=14850,
        h_active=1920,
        h_blank=280,
        h_fp=88,
        h_sync=44,
        v_active=1080,
        v_blank=45,
        v_fp=4,
        v_sync=5,
    )
    # Descriptor 2: 1920x1080 @ 50.00 Hz (CEA VIC 31, 148.50 MHz)
    b0[72:90] = make_dtd(
        pclk_10khz=14850,
        h_active=1920,
        h_blank=720,
        h_fp=528,
        h_sync=44,
        v_active=1080,
        v_blank=45,
        v_fp=4,
        v_sync=5,
    )
    # Descriptor 3: Range Limits (48-62 Hz, 15-70 kHz, Max 160 MHz -> blocks 4K & 10-bit deep color)
    b0[90:108] = make_range_limits(min_v=48, max_v=62, min_h=15, max_h=70, max_pclk_mhz=160)
    # Descriptor 4: Product Name
    b0[108:126] = make_name_descriptor("SAFE_1080P_8B")
    b0[126] = 1  # 1 extension block (CEA-861)
    block0 = finalize_block(b0)

    # --- Block 1: CEA-861 Rev 3 Extension (Strict HDMI 1.4 8-bit SDR, NO Deep Color, NO HDR, NO FRL) ---
    b1 = bytearray(128)
    b1[0] = 0x02  # CEA-861 tag
    b1[1] = 0x03  # Revision 3
    # Byte 3: Basic Audio (bit 6 = 1), YCbCr 4:2:2 (bit 4 = 1 for low-BW fallback), YCbCr 4:4:4 = 0, 1 native DTD
    b1[3] = 0x51

    data_blocks = bytearray()
    # Video Data Block (tag 2, len 3): VIC 16 (1080p60 native=0x90), VIC 31 (1080p50=0x1F), VIC 4 (720p60=0x04)
    data_blocks.extend([0x43, 0x90, 0x1F, 0x04])
    # Audio Data Block (tag 1, len 3): LPCM 2ch, 48/44.1 kHz, 16/24-bit
    data_blocks.extend([0x23, 0x09, 0x06, 0x05])
    # HDMI 1.4 VSDB (tag 3, len 5): IEEE OUI 00-0C-03, Physical Address 1.0.0.0.
    # Omitting byte 6 explicitly advertises NO Deep Color (8-bit ONLY). No HF-VSDB => NO HDMI 2.1 FRL!
    data_blocks.extend([0x65, 0x03, 0x0C, 0x00, 0x10, 0x00])

    dtd_offset = 4 + len(data_blocks)
    b1[2] = dtd_offset
    b1[4:dtd_offset] = data_blocks

    # Add 1280x720 @ 60.00 Hz DTD (CEA VIC 4, 74.25 MHz) as safe fallback
    dtd_720p = make_dtd(
        pclk_10khz=7425,
        h_active=1280,
        h_blank=370,
        h_fp=110,
        h_sync=40,
        v_active=720,
        v_blank=30,
        v_fp=5,
        v_sync=5,
    )
    b1[dtd_offset : dtd_offset + 18] = dtd_720p
    block1 = finalize_block(b1)
    return block0 + block1


def main() -> None:
    edid = build_clean_1080p_8bit_edid()
    out_dir = pathlib.Path(__file__).resolve().parent
    bin_path = out_dir / "clean-1080p-8bit-hdmi14.edid"
    b64_path = out_dir / "clean-1080p-8bit-hdmi14.edid.b64"
    bin_path.write_bytes(edid)
    b64_path.write_text(base64.b64encode(edid).decode("ascii") + "\n")
    print(f"Wrote {len(edid)} bytes -> {bin_path.name}")
    print(f"Base64 -> {b64_path.name}")
    print(f"Block 0 checksum sum % 256 = {sum(edid[:128]) % 256}")
    print(f"Block 1 checksum sum % 256 = {sum(edid[128:]) % 256}")


if __name__ == "__main__":
    main()
