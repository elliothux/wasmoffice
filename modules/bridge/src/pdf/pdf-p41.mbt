///|
fn p41_opt_str_json(value : String?) -> Json {
  match value {
    Some(s) => Json::string(s)
    None => Json::null()
  }
}

///|
fn p41_opt_i32_json(value : Int32?) -> Json {
  match value {
    Some(v) => Json(v.to_double())
    None => Json::null()
  }
}

///|
fn p41_opt_i32_arr_json(value : Array[Int32]?) -> Json {
  match value {
    Some(arr) => Json::array(arr.map(v => Json(v.to_double())))
    None => Json::null()
  }
}

///|
fn p41_opt_f64_arr_json(value : Array[Double]?) -> Json {
  match value {
    Some(arr) => Json::array(arr.map(v => Json::number(v)))
    None => Json::null()
  }
}

///|
fn p41_signature_entry_json(entry : @model.PdfSignatureEntry) -> Json {
  {
    "id": entry.id,
    "index": entry.index,
    "kind": entry.kind,
    "fieldName": entry.fieldName,
    "pageId": p41_opt_str_json(entry.pageId),
    "rect": p41_opt_f64_arr_json(entry.rect),
    "filter": p41_opt_str_json(entry.filter),
    "subFilter": p41_opt_str_json(entry.subFilter),
    "name": p41_opt_str_json(entry.name),
    "signingReason": p41_opt_str_json(entry.signingReason),
    "location": p41_opt_str_json(entry.location),
    "signingTime": p41_opt_str_json(entry.signingTime),
    "byteRange": p41_opt_i32_arr_json(entry.byteRange),
    "contentsLength": entry.contentsLength,
    "coveredLength": entry.coveredLength,
    "coversFullDocument": entry.coversFullDocument,
    "incrementalUpdatesAfter": entry.incrementalUpdatesAfter,
    "uncoveredTailBytes": entry.uncoveredTailBytes,
    "permissionLevel": entry.permissionLevel,
    "hasDocMdp": entry.hasDocMdp,
    "docMdpP": p41_opt_i32_json(entry.docMdpP),
    "hasFieldMdp": entry.hasFieldMdp,
    "fieldMdpAction": p41_opt_str_json(entry.fieldMdpAction),
    "hasPermsRef": entry.hasPermsRef,
    "structureStatus": entry.structureStatus,
    "reason": entry.reason,
  }
}

///|
let p41_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "inspectPdfSignatures": (_context, session, input) => {
    let command : @proto.InspectPdfSignaturesRequest = @common.request(input)
    let report = session.inspect_signatures(command.revision.value)
    let payload : Json = {
      "revision": report.revision,
      "fileSize": report.fileSize,
      "sourceDigest": report.sourceDigest,
      "hasUnsavedEdits": report.hasUnsavedEdits,
      "encrypted": report.encrypted,
      "certified": report.certified,
      "hasSignature": report.hasSignature,
      "signatures": Json::array(report.signatures.map(p41_signature_entry_json)),
      "warnings": report.warnings,
    }
    payload.stringify()
  },
  "extractPdfSignatureMaterial": (context, session, input) => {
    let command : @proto.ExtractPdfSignatureMaterialRequest = @common.request(
      input,
    )
    let max_bytes = command.maxBytes
      .map(v => v.value)
      .unwrap_or(@model.SigMaxMaterialBytes)
    let material = session.extract_signature_material(
      command.revision.value,
      signature_id=command.signatureId,
      index=command.index.map(v => v.value),
      digest_only=command.digestOnly.unwrap_or(false),
      max_bytes~,
    )
    let contents_slot = context.output.add(material.contentsBytes)
    let signed_data_slot = context.output.add(material.signedDataBytes)
    let payload : Json = {
      "signatureId": material.signatureId,
      "index": material.index,
      "filter": p41_opt_str_json(material.filter),
      "subFilter": p41_opt_str_json(material.subFilter),
      "name": p41_opt_str_json(material.name),
      "signingReason": p41_opt_str_json(material.signingReason),
      "location": p41_opt_str_json(material.location),
      "signingTime": p41_opt_str_json(material.signingTime),
      "byteRange": Json::array(material.byteRange.map(v => Json(v.to_double()))),
      "coveredLength": material.coveredLength,
      "coversFullDocument": material.coversFullDocument,
      "incrementalUpdatesAfter": material.incrementalUpdatesAfter,
      "permissionLevel": material.permissionLevel,
      "structureStatus": material.structureStatus,
      "reason": material.reason,
      "digestSha256": material.digestSha256,
      "digestOnly": material.digestOnly,
      "contentsSlot": contents_slot,
      "signedDataSlot": signed_data_slot,
      "contentsBytes": material.contentsBytes.length(),
      "signedDataBytes": material.signedDataBytes.length(),
    }
    payload.stringify()
  },
  "preparePdfIncrementalSign": (context, session, input) => {
    let command : @proto.PreparePdfIncrementalSignRequest = @common.request(
      input,
    )
    let reserved = command.reservedContentsBytes
      .map(v => v.value)
      .unwrap_or(@model.SignDefaultReservedContentsBytes)
    let result = session.prepare_incremental_sign(
      command.revision.value,
      field_name=command.fieldName,
      page_id=command.pageId,
      rect=command.rect.map(arr => arr.map(v => v.value)),
      reason=command.reason,
      location=command.location,
      signer_name=command.signerName,
      signing_time=command.signingTime,
      filter=command.filter,
      sub_filter=command.subFilter,
      doc_mdp_p=command.docMdpP.map(v => v.value),
      reserved_contents_bytes=reserved,
      request_id=command.requestId,
    )
    let signed_data_slot = context.output.add(result.signedData)
    let out : @proto.PreparePdfIncrementalSignResult = {
      requestId: result.requestId,
      sourceDigest: result.sourceDigest,
      revision: result.revision,
      byteRange: result.byteRange,
      reservedContentsBytes: result.reservedContentsBytes,
      digestSha256: result.digestSha256,
      signedDataSlot: { slot: signed_data_slot, },
      signedDataBytes: result.signedData.length(),
    }
    ToJson::to_json(out).stringify()
  },
  "commitPdfIncrementalSign": (context, session, input) => {
    let command : @proto.CommitPdfIncrementalSignRequest = @common.request(
      input,
    )
    let der = context.inputs.read(
      command.signatureDer.slot,
      @model.SignMaxReservedContentsBytes,
    )
    let result = session.commit_incremental_sign(
      command.revision.value,
      command.requestId,
      command.sourceDigest,
      der,
    )
    let out : @proto.CommitPdfIncrementalSignResult = {
      requestId: result.requestId,
      sourceDigest: result.sourceDigest,
      revision: result.revision,
      byteRange: result.byteRange,
      contentsLength: result.contentsLength,
      bytes: { slot: context.output.add(result.bytes), },
    }
    ToJson::to_json(out).stringify()
  },
  "cancelPdfIncrementalSign": (_context, session, input) => {
    let command : @proto.CancelPdfIncrementalSignRequest = @common.request(
      input,
    )
    if command.revision is Some(rev) {
      guard rev.value == session.revision else {
        @failure.reject("stale-revision", "PDF revision changed")
      }
    }
    let cancelled = session.cancel_incremental_sign(
      request_id=command.requestId,
    )
    let out : @proto.CancelPdfIncrementalSignResult = { cancelled, }
    ToJson::to_json(out).stringify()
  },
}
