// Shared fMP4 box parsing and codec-string extraction for the web players.
(function () {
  "use strict";

  const hex = (v) => v.toString(16).toUpperCase().padStart(2, "0");

  // RFC 6381 codec string for an HEVC track, from the hvcC box payload
  // (General_profile/tier/level fields, ISO/IEC 14496-15 Annex E). The camera
  // muxes hvc1 with the parameter sets in hvcC, so the sample entry is always
  // "hvc1".
  function hevcCodecString(base) {
    const b1 = base[1];
    const space = (b1 >> 6) & 0x03;
    const tier = (b1 >> 5) & 0x01;
    const profile = b1 & 0x1f;
    // general_profile_compatibility_flags is a 32-bit value whose RFC 6381
    // rendering is the bit-reversed field as lowercase hex.
    let compat = 0;
    for (let i = 0; i < 4; i++) compat = (compat * 256 + base[2 + i]) >>> 0;
    let rev = 0;
    for (let i = 0; i < 32; i++) {
      rev = ((rev << 1) | (compat & 1)) >>> 0;
      compat >>>= 1;
    }
    // general_constraint_indicator_flags: six bytes with trailing zeros
    // trimmed.
    let constraints = "";
    for (let i = 11; i >= 6; i--) {
      if (base[i] !== 0) {
        for (let k = 6; k <= i; k++) constraints += hex(base[k]);
        break;
      }
    }
    const spaceLetter = ["", "A", "B", "C"][space] || "";
    const tierLetter = tier ? "H" : "L";
    let codec =
      "hvc1." +
      spaceLetter +
      profile +
      "." +
      rev.toString(16) +
      "." +
      tierLetter +
      base[12];
    if (constraints) codec += "." + constraints;
    return codec;
  }

  // Some prudynt builds build the hvcC profile_tier_level from the raw,
  // still emulation-escaped VPS bytes. The copied 0x000003 sequences shift the
  // compatibility/constraint flags and general_level_idc to the wrong offsets,
  // so the level reads as 0 and the codec string is invalid. Rebuild the 12
  // header bytes from the VPS NAL the record already carries.
  function deescapeNal(nal) {
    const out = [];
    for (let i = 0; i < nal.length; i++) {
      if (
        i + 2 < nal.length &&
        nal[i] === 0 &&
        nal[i + 1] === 0 &&
        nal[i + 2] === 3
      ) {
        out.push(0, 0);
        i += 2;
      } else {
        out.push(nal[i]);
      }
    }
    return Uint8Array.from(out);
  }

  function repairHvcC(u8) {
    let typeAt = -1;
    for (let i = 0; i + 8 <= u8.length; i++) {
      if (
        u8[i] === 0x68 &&
        u8[i + 1] === 0x76 &&
        u8[i + 2] === 0x63 &&
        u8[i + 3] === 0x43
      ) {
        typeAt = i;
        break;
      }
    }
    if (typeAt < 4) return;

    const boxStart = typeAt - 4;
    const boxSize =
      ((u8[boxStart] << 24) |
        (u8[boxStart + 1] << 16) |
        (u8[boxStart + 2] << 8) |
        u8[boxStart + 3]) >>>
      0;
    const payloadStart = typeAt + 4;
    const payloadEnd = payloadStart + boxSize - 8;
    if (boxSize < 31 || payloadEnd > u8.length) return;

    let off = payloadStart + 22;
    const numArrays = u8[off++];
    let vps = null;
    for (let a = 0; a < numArrays && off + 3 <= payloadEnd; a++) {
      const nalType = u8[off] & 0x3f;
      off += 1;
      const count = (u8[off] << 8) | u8[off + 1];
      off += 2;
      for (let n = 0; n < count; n++) {
        if (off + 2 > payloadEnd) return;
        const len = (u8[off] << 8) | u8[off + 1];
        off += 2;
        if (off + len > payloadEnd) return;
        if (nalType === 32 && !vps) vps = u8.subarray(off, off + len);
        off += len;
      }
    }
    if (!vps || vps.length < 18) return;

    const ptl = deescapeNal(vps);
    if (ptl.length < 18) return;
    for (let k = 0; k < 12; k++) u8[payloadStart + 1 + k] = ptl[6 + k];
  }

  function codecFromInit(u8) {
    repairHvcC(u8);
    let videoCodec = "avc1.42E01E";
    let hevc = false;
    let hasAudio = false;
    for (let i = 0; i + 8 <= u8.length; i++) {
      if (
        u8[i] === 0x68 &&
        u8[i + 1] === 0x76 &&
        u8[i + 2] === 0x63 &&
        u8[i + 3] === 0x43
      ) {
        videoCodec = hevcCodecString(u8.subarray(i + 4));
        hevc = true;
      } else if (
        !hevc &&
        u8[i] === 0x61 &&
        u8[i + 1] === 0x76 &&
        u8[i + 2] === 0x63 &&
        u8[i + 3] === 0x43
      ) {
        videoCodec = `avc1.${hex(u8[i + 5])}${hex(u8[i + 6])}${hex(u8[i + 7])}`;
      } else if (
        u8[i] === 0x6d &&
        u8[i + 1] === 0x70 &&
        u8[i + 2] === 0x34 &&
        u8[i + 3] === 0x61
      ) {
        hasAudio = true;
      }
    }
    return {
      hevc: hevc,
      codec: videoCodec,
      mime: hasAudio
        ? `video/mp4; codecs="${videoCodec}, mp4a.40.2"`
        : `video/mp4; codecs="${videoCodec}"`,
    };
  }

  function boxAt(u8, off) {
    if (off + 8 > u8.length) return null;
    const size =
      ((u8[off] << 24) |
        (u8[off + 1] << 16) |
        (u8[off + 2] << 8) |
        u8[off + 3]) >>>
      0;
    if (size < 8 || off + size > u8.length) return null;
    return {
      type: String.fromCharCode(
        u8[off + 4],
        u8[off + 5],
        u8[off + 6],
        u8[off + 7],
      ),
      size,
    };
  }

  function concat(a, b) {
    const out = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }

  // Payload of the first direct child box of `type`, or null.
  function findBoxPayload(bytes, type) {
    let off = 0;
    let b;
    while ((b = boxAt(bytes, off))) {
      if (b.type === type) return bytes.subarray(off + 8, off + b.size);
      off += b.size;
    }
    return null;
  }

  window.ThinginoFmp4 = { hex, boxAt, concat, codecFromInit, findBoxPayload };
})();
