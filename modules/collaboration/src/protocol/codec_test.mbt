///|
fn bytes_to_hex(bytes : Bytes) -> String {
  let hex = "0123456789abcdef"
  let sb = StringBuilder()
  for i in 0..<bytes.length() {
    let b = bytes[i].to_int()
    sb.write_char(hex[(b >> 4) & 0x0F].to_int().unsafe_to_char())
    sb.write_char(hex[b & 0x0F].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn make_obj(pairs : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map([])
  for p in pairs {
    map[p.0] = p.1
  }
  Json(map)
}

///|
fn expect_frame_err(
  f : () -> Unit raise @protocol.FrameError,
  expected : @protocol.CollabErrorCode,
) -> Unit raise {
  let mut got : @protocol.CollabErrorCode? = None
  f() catch {
    @protocol.FrameError(code~, ..) => got = Some(code)
  }
  assert_eq(got, Some(expected))
}

///|
test "stable error code strings round-trip" {
  let codes : Array[(@protocol.CollabErrorCode, String)] = [
    (WrongGeneration, "wrong-generation"),
    (MissingDependency, "missing-dependency"),
    (Forbidden, "forbidden"),
    (LimitExceeded, "limit-exceeded"),
    (Conflict, "conflict"),
    (StorageUnavailable, "storage-unavailable"),
    (Unsupported, "unsupported"),
  ]
  for pair in codes {
    assert_eq(pair.0.as_str(), pair.1)
    assert_eq(@protocol.CollabErrorCode::from_str(pair.1), Some(pair.0))
  }
  assert_eq(@protocol.CollabErrorCode::from_str("unknown"), None)
}

///|
test "canonical u64 decimal validation" {
  assert_true(@protocol.is_canonical_u64_decimal("0"))
  assert_true(@protocol.is_canonical_u64_decimal("42"))
  assert_true(@protocol.is_canonical_u64_decimal("18446744073709551615"))
  assert_eq(@protocol.parse_u64_decimal("0"), 0UL)
  assert_eq(@protocol.parse_u64_decimal("9007199254740993"), 9007199254740993UL)
  assert_eq(
    @protocol.parse_u64_decimal("18446744073709551615"),
    18446744073709551615UL,
  )
  assert_eq(
    @protocol.format_u64_decimal(18446744073709551615UL),
    "18446744073709551615",
  )

  for bad in ["", "01", "00", "-1", "+1", "12a", "18446744073709551616"] {
    assert_false(@protocol.is_canonical_u64_decimal(bad))
    expect_frame_err(
      () => {
        let _ = @protocol.parse_u64_decimal(bad)
      },
      Unsupported,
    )
  }
}

///|
test "golden vectors for every WOCB v1 msgType" {
  let cases : Array[(@protocol.FrameMsgType, Json, Bytes, String)] = [
    (
      Hello,
      make_obj([("docId", Json("d1")), ("gen", Json("1")), ("ver", Json(1))]),
      b"",
      "574f43420101000020000000000000007b22646f634964223a226431222c2267656e223a2231222c22766572223a317d",
    ),
    (
      Welcome,
      make_obj([("gen", Json("1")), ("serverSeq", Json("0"))]),
      b"",
      "574f4342010200001b000000000000007b2267656e223a2231222c22736572766572536571223a2230227d",
    ),
    (
      Sync,
      make_obj([("serverSeq", Json("5"))]),
      b"\x01\x02",
      "574f43420103000011000000020000007b22736572766572536571223a2235227d0102",
    ),
    (
      Tx,
      make_obj([("lamport", Json("9")), ("txId", Json("r1:1"))]),
      b"abc",
      "574f4342010400001d000000030000007b226c616d706f7274223a2239222c2274784964223a2272313a31227d616263",
    ),
    (
      Ack,
      make_obj([("serverSeq", Json("12")), ("txId", Json("r1:1"))]),
      b"",
      "574f43420105000020000000000000007b22736572766572536571223a223132222c2274784964223a2272313a31227d",
    ),
    (
      Gap,
      make_obj([("from", Json("3")), ("to", Json("7"))]),
      b"",
      "574f43420106000015000000000000007b2266726f6d223a2233222c22746f223a2237227d",
    ),
    (
      Reject,
      make_obj([("code", Json("conflict")), ("txId", Json("r1:2"))]),
      b"",
      "574f43420107000021000000000000007b22636f6465223a22636f6e666c696374222c2274784964223a2272313a32227d",
    ),
    (
      Presence,
      make_obj([("replicaId", Json("r1"))]),
      b"\xaa",
      "574f43420108000012000000010000007b227265706c6963614964223a227231227daa",
    ),
    (
      Chunk,
      make_obj([("idx", Json(0)), ("total", Json("4"))]),
      b"\xde\xad\xbe\xef",
      "574f43420109000015000000040000007b22696478223a302c22746f74616c223a2234227ddeadbeef",
    ),
  ]
  for c in cases {
    let encoded = @protocol.encode_frame(c.0, c.1, c.2)
    assert_eq(bytes_to_hex(encoded), c.3)
    let decoded = @protocol.decode_frame(encoded)
    assert_eq(decoded.msg_type, c.0)
    assert_eq(decoded.flags, 0)
    assert_eq(decoded.extensions.length(), 0)
    assert_eq(decoded.body, c.2)
    assert_eq(decoded.meta, c.1)
  }
}

///|
test "optional skippable TLV extension golden vector" {
  let meta = make_obj([("txId", Json("t1"))])
  let exts : Array[@protocol.FrameExtension] = [
    { tag: 0x9001, payload: b"\x01\x02\x03", },
    { tag: 0xFFFE, payload: b"", },
  ]
  let encoded = @protocol.encode_frame(Tx, meta, b"\x42", extensions=exts)
  // Header layout: flags=0x0100 (LE: 00 01), headerLen=4+13+2+(6+3)+(6+0)=34 (0x22), bodyLen=1
  let expected_hex = "574f43420104000122000000010000000d0000007b2274784964223a227431227d0200019003000000010203feff0000000042"
  assert_eq(bytes_to_hex(encoded), expected_hex)
  let decoded = @protocol.decode_frame(encoded)
  assert_eq(decoded.msg_type, Tx)
  assert_eq(decoded.flags, @protocol.FlagHasExtensions)
  assert_eq(decoded.extensions.length(), 2)
  assert_eq(decoded.extensions[0].tag, 0x9001)
  assert_eq(decoded.extensions[0].payload, b"\x01\x02\x03")
  assert_eq(decoded.extensions[1].tag, 0xFFFE)
  assert_eq(decoded.extensions[1].payload, b"")
  assert_eq(decoded.body, b"\x42")
  assert_eq(decoded.meta, meta)
}

///|
test "reject wrong magic, wrong version, unknown msgType, required flags, truncation, overflow" {
  let good = @protocol.encode_frame(
    Ack,
    make_obj([("serverSeq", Json("1"))]),
    b"",
  )

  // Wrong magic
  let bad_magic = good.to_array()
  bad_magic[0] = b'X'
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(Bytes::from_array(bad_magic))
    },
    Unsupported,
  )

  // Wrong version
  let bad_ver = good.to_array()
  bad_ver[4] = b'\x02'
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(Bytes::from_array(bad_ver))
    },
    Unsupported,
  )

  // Unknown msgType
  let bad_type = good.to_array()
  bad_type[5] = b'\x0a'
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(Bytes::from_array(bad_type))
    },
    Unsupported,
  )

  // Unknown required flag bit 0x0001
  let bad_flag = good.to_array()
  bad_flag[6] = b'\x01'
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(Bytes::from_array(bad_flag))
    },
    Unsupported,
  )

  // Unknown required flag bit 0x0080
  let bad_flag2 = good.to_array()
  bad_flag2[6] = b'\x80'
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(Bytes::from_array(bad_flag2))
    },
    Unsupported,
  )

  // Truncated shorter than 16 bytes
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(b"WOCB\x01\x01")
    },
    Unsupported,
  )

  // Truncated payload
  let trunc = Bytes::from_iter(good[0:good.length() - 1].iter())
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(trunc)
    },
    Unsupported,
  )

  // Trailing bytes
  let extra = good.to_array()
  extra.push(b'\x00')
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(Bytes::from_array(extra))
    },
    Unsupported,
  )

  // Overflow headerLen = 0xFFFFFFFF
  let ovf_hdr = Bytes::from_array([
    b'W', b'O', b'C', b'B', b'\x01', b'\x04', b'\x00', b'\x00', b'\xFF', b'\xFF',
    b'\xFF', b'\xFF', b'\x00', b'\x00', b'\x00', b'\x00',
  ])
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(ovf_hdr)
    },
    LimitExceeded,
  )

  // Overflow bodyLen = 0xFFFFFFFF
  let ovf_body = Bytes::from_array([
    b'W', b'O', b'C', b'B', b'\x01', b'\x04', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\xFF', b'\xFF', b'\xFF', b'\xFF',
  ])
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(ovf_body)
    },
    LimitExceeded,
  )

  // Overflow TLV length inside extended header
  let ovf_tlv = Bytes::from_array([
    b'W', b'O', b'C', b'B', b'\x01', b'\x04', b'\x00', b'\x01', b'\x0E', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00',
    // metaJsonLen = 2 ("{}")
     b'\x02', b'\x00', b'\x00', b'\x00', b'{', b'}',
    // extCount = 1
     b'\x01', b'\x00',
    // tag = 0x9001, len = 0xFFFFFFFF
     b'\x01', b'\x90', b'\xFF', b'\xFF', b'\xFF', b'\xFF',
  ])
  expect_frame_err(
    () => {
      let _ = @protocol.decode_frame(ovf_tlv)
    },
    Unsupported,
  )
}

///|
test "enforce 1 MiB frame limit and 4 KiB presence limit (exact and +1)" {
  let meta = make_obj([("r", Json("1"))])
  let meta_len = @protocol.encode_canonical_json(meta).length()
  let presence_exact_body = Bytes::make(
    @protocol.DefaultMaxPresenceFrameBytes -
    @protocol.FrameHeaderSize -
    meta_len,
    b'\x01',
  )
  let p_ok = @protocol.encode_frame(Presence, meta, presence_exact_body)
  assert_eq(p_ok.length(), @protocol.DefaultMaxPresenceFrameBytes)
  let _ = @protocol.decode_frame(p_ok)

  let presence_over_body = Bytes::make(
    presence_exact_body.length() + 1,
    b'\x01',
  )
  expect_frame_err(
    () => {
      let _ = @protocol.encode_frame(Presence, meta, presence_over_body)
    },
    LimitExceeded,
  )

  let tx_exact_body = Bytes::make(
    @protocol.DefaultMaxFrameBytes - @protocol.FrameHeaderSize - meta_len,
    b'\x02',
  )
  let tx_ok = @protocol.encode_frame(Tx, meta, tx_exact_body)
  assert_eq(tx_ok.length(), @protocol.DefaultMaxFrameBytes)
  let _ = @protocol.decode_frame(tx_ok)

  let tx_over_body = Bytes::make(tx_exact_body.length() + 1, b'\x02')
  expect_frame_err(
    () => {
      let _ = @protocol.encode_frame(Tx, meta, tx_over_body)
    },
    LimitExceeded,
  )
}
