///|
pub const SdkVersion : String = "0.0.4"

///|
pub fn abi_version() -> Int32 {
  @proto.abi_version()
}

///|
pub fn sdk_version() -> String {
  SdkVersion
}
