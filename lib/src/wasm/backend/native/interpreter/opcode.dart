// ignore_for_file: public_member_api_docs

abstract final class Opcodes {
  // Only relaxed SIMD uses two bytes in the packed representation.
  // Check the full u32 first so high bits can never overlap the prefix.
  static int prefixed(int prefix, int subOpcode) {
    if (subOpcode <= 0xff) return (prefix << 8) | subOpcode;
    if (prefix == 0xfd && subOpcode <= 0xffff) {
      return (prefix << 16) | subOpcode;
    }
    throw FormatException(
      'Unknown opcode prefix $prefix, subopcode $subOpcode.',
    );
  }

  static int gc(int subOpcode, bool customDescriptors) {
    final opcode = prefixed(0xfb, subOpcode);
    if (!customDescriptors &&
        opcode >= structNewDesc &&
        opcode <= brOnCastDescEqFail) {
      throw const FormatException('Custom descriptors are disabled.');
    }
    return opcode;
  }

  static bool isAtomicMemory(int opcode) =>
      (opcode >= memoryAtomicNotify && opcode <= memoryAtomicWait64) ||
      (opcode >= i32AtomicLoad && opcode <= i64AtomicRmw32CmpxchgU);

  // Loads, stores and each RMW family have the same seven encodings, in
  // order: i32, i64, i32.8, i32.16, i64.8, i64.16, i64.32.
  static int atomicLane(int opcode) => (opcode - i32AtomicLoad) % 7;

  static int atomicAlignment(int opcode) {
    if (opcode < i32AtomicLoad) return opcode == memoryAtomicWait64 ? 3 : 2;
    return const [2, 3, 0, 1, 0, 1, 2][atomicLane(opcode)];
  }

  static const int unreachable = 0x00;
  static const int nop = 0x01;

  static const int block = 0x02;
  static const int loop = 0x03;
  static const int if_ = 0x04;
  static const int else_ = 0x05;
  static const int throwTag = 0x08;
  static const int throwRef = 0x0a;

  static const int end = 0x0b;
  static const int br = 0x0c;
  static const int brIf = 0x0d;
  static const int brTable = 0x0e;
  static const int return_ = 0x0f;

  static const int call = 0x10;
  static const int callIndirect = 0x11;
  static const int returnCall = 0x12;
  static const int returnCallIndirect = 0x13;
  static const int callRef = 0x14;
  static const int returnCallRef = 0x15;

  static const int drop = 0x1a;
  static const int select = 0x1b;
  static const int selectT = 0x1c;

  static const int localGet = 0x20;
  static const int localSet = 0x21;
  static const int localTee = 0x22;
  static const int globalGet = 0x23;
  static const int globalSet = 0x24;
  static const int tableGet = 0x25;
  static const int tableSet = 0x26;

  static const int i32Load = 0x28;
  static const int i64Load = 0x29;
  static const int f32Load = 0x2a;
  static const int f64Load = 0x2b;
  static const int i32Load8S = 0x2c;
  static const int i32Load8U = 0x2d;
  static const int i32Load16S = 0x2e;
  static const int i32Load16U = 0x2f;
  static const int i64Load8S = 0x30;
  static const int i64Load8U = 0x31;
  static const int i64Load16S = 0x32;
  static const int i64Load16U = 0x33;
  static const int i64Load32S = 0x34;
  static const int i64Load32U = 0x35;
  static const int i32Store = 0x36;
  static const int i64Store = 0x37;
  static const int f32Store = 0x38;
  static const int f64Store = 0x39;
  static const int i32Store8 = 0x3a;
  static const int i32Store16 = 0x3b;
  static const int i64Store8 = 0x3c;
  static const int i64Store16 = 0x3d;
  static const int i64Store32 = 0x3e;

  static const int memorySize = 0x3f;
  static const int memoryGrow = 0x40;

  static const int i32Const = 0x41;
  static const int i64Const = 0x42;
  static const int f32Const = 0x43;
  static const int f64Const = 0x44;

  static const int i32Eqz = 0x45;
  static const int i32Eq = 0x46;
  static const int i32Ne = 0x47;
  static const int i32LtS = 0x48;
  static const int i32LtU = 0x49;
  static const int i32GtS = 0x4a;
  static const int i32GtU = 0x4b;
  static const int i32LeS = 0x4c;
  static const int i32LeU = 0x4d;
  static const int i32GeS = 0x4e;
  static const int i32GeU = 0x4f;

  static const int i64Eqz = 0x50;
  static const int i64Eq = 0x51;
  static const int i64Ne = 0x52;
  static const int i64LtS = 0x53;
  static const int i64LtU = 0x54;
  static const int i64GtS = 0x55;
  static const int i64GtU = 0x56;
  static const int i64LeS = 0x57;
  static const int i64LeU = 0x58;
  static const int i64GeS = 0x59;
  static const int i64GeU = 0x5a;

  static const int f32Eq = 0x5b;
  static const int f32Ne = 0x5c;
  static const int f32Lt = 0x5d;
  static const int f32Gt = 0x5e;
  static const int f32Le = 0x5f;
  static const int f32Ge = 0x60;

  static const int f64Eq = 0x61;
  static const int f64Ne = 0x62;
  static const int f64Lt = 0x63;
  static const int f64Gt = 0x64;
  static const int f64Le = 0x65;
  static const int f64Ge = 0x66;

  static const int i32Clz = 0x67;
  static const int i32Ctz = 0x68;
  static const int i32Popcnt = 0x69;
  static const int i32Add = 0x6a;
  static const int i32Sub = 0x6b;
  static const int i32Mul = 0x6c;
  static const int i32DivS = 0x6d;
  static const int i32DivU = 0x6e;
  static const int i32RemS = 0x6f;
  static const int i32RemU = 0x70;
  static const int i32And = 0x71;
  static const int i32Or = 0x72;
  static const int i32Xor = 0x73;
  static const int i32Shl = 0x74;
  static const int i32ShrS = 0x75;
  static const int i32ShrU = 0x76;
  static const int i32Rotl = 0x77;
  static const int i32Rotr = 0x78;

  static const int i64Clz = 0x79;
  static const int i64Ctz = 0x7a;
  static const int i64Popcnt = 0x7b;
  static const int i64Add = 0x7c;
  static const int i64Sub = 0x7d;
  static const int i64Mul = 0x7e;
  static const int i64DivS = 0x7f;
  static const int i64DivU = 0x80;
  static const int i64RemS = 0x81;
  static const int i64RemU = 0x82;
  static const int i64And = 0x83;
  static const int i64Or = 0x84;
  static const int i64Xor = 0x85;
  static const int i64Shl = 0x86;
  static const int i64ShrS = 0x87;
  static const int i64ShrU = 0x88;
  static const int i64Rotl = 0x89;
  static const int i64Rotr = 0x8a;

  static const int f32Abs = 0x8b;
  static const int f32Neg = 0x8c;
  static const int f32Ceil = 0x8d;
  static const int f32Floor = 0x8e;
  static const int f32Trunc = 0x8f;
  static const int f32Nearest = 0x90;
  static const int f32Sqrt = 0x91;
  static const int f32Add = 0x92;
  static const int f32Sub = 0x93;
  static const int f32Mul = 0x94;
  static const int f32Div = 0x95;
  static const int f32Min = 0x96;
  static const int f32Max = 0x97;
  static const int f32CopySign = 0x98;

  static const int f64Abs = 0x99;
  static const int f64Neg = 0x9a;
  static const int f64Ceil = 0x9b;
  static const int f64Floor = 0x9c;
  static const int f64Trunc = 0x9d;
  static const int f64Nearest = 0x9e;
  static const int f64Sqrt = 0x9f;
  static const int f64Add = 0xa0;
  static const int f64Sub = 0xa1;
  static const int f64Mul = 0xa2;
  static const int f64Div = 0xa3;
  static const int f64Min = 0xa4;
  static const int f64Max = 0xa5;
  static const int f64CopySign = 0xa6;

  static const int i32WrapI64 = 0xa7;
  static const int i32TruncF32S = 0xa8;
  static const int i32TruncF32U = 0xa9;
  static const int i32TruncF64S = 0xaa;
  static const int i32TruncF64U = 0xab;
  static const int i64ExtendI32S = 0xac;
  static const int i64ExtendI32U = 0xad;
  static const int i64TruncF32S = 0xae;
  static const int i64TruncF32U = 0xaf;
  static const int i64TruncF64S = 0xb0;
  static const int i64TruncF64U = 0xb1;
  static const int f32ConvertI32S = 0xb2;
  static const int f32ConvertI32U = 0xb3;
  static const int f32ConvertI64S = 0xb4;
  static const int f32ConvertI64U = 0xb5;
  static const int f32DemoteF64 = 0xb6;
  static const int f64ConvertI32S = 0xb7;
  static const int f64ConvertI32U = 0xb8;
  static const int f64ConvertI64S = 0xb9;
  static const int f64ConvertI64U = 0xba;
  static const int f64PromoteF32 = 0xbb;
  static const int i32ReinterpretF32 = 0xbc;
  static const int i64ReinterpretF64 = 0xbd;
  static const int f32ReinterpretI32 = 0xbe;
  static const int f64ReinterpretI64 = 0xbf;

  static const int i32Extend8S = 0xc0;
  static const int i32Extend16S = 0xc1;
  static const int i64Extend8S = 0xc2;
  static const int i64Extend16S = 0xc3;
  static const int i64Extend32S = 0xc4;

  static const int refNull = 0xd0;
  static const int refIsNull = 0xd1;
  static const int refFunc = 0xd2;
  static const int refEq = 0xd3;
  static const int refAsNonNull = 0xd4;
  static const int brOnNull = 0xd5;
  static const int brOnNonNull = 0xd6;
  static const int tryTable = 0x1f;

  // 0xFD prefixed pseudo-opcodes encoded as (0xFD00 | subopcode)
  static const int v128Load = 0xfd00;
  static const int v128Load8x8S = 0xfd01;
  static const int v128Load8x8U = 0xfd02;
  static const int v128Load16x4S = 0xfd03;
  static const int v128Load16x4U = 0xfd04;
  static const int v128Load32x2S = 0xfd05;
  static const int v128Load32x2U = 0xfd06;
  static const int v128Load8Splat = 0xfd07;
  static const int v128Load16Splat = 0xfd08;
  static const int v128Load32Splat = 0xfd09;
  static const int v128Load64Splat = 0xfd0a;
  static const int v128Store = 0xfd0b;
  static const int v128Const = 0xfd0c;
  static const int i8x16Shuffle = 0xfd0d;
  static const int i8x16Swizzle = 0xfd0e;
  static const int i8x16Splat = 0xfd0f;
  static const int i16x8Splat = 0xfd10;
  static const int i32x4Splat = 0xfd11;
  static const int i64x2Splat = 0xfd12;
  static const int f32x4Splat = 0xfd13;
  static const int f64x2Splat = 0xfd14;
  static const int i8x16ExtractLaneS = 0xfd15;
  static const int i8x16ExtractLaneU = 0xfd16;
  static const int i8x16ReplaceLane = 0xfd17;
  static const int i16x8ExtractLaneS = 0xfd18;
  static const int i16x8ExtractLaneU = 0xfd19;
  static const int i16x8ReplaceLane = 0xfd1a;
  static const int i32x4ExtractLane = 0xfd1b;
  static const int i32x4ReplaceLane = 0xfd1c;
  static const int i64x2ExtractLane = 0xfd1d;
  static const int i64x2ReplaceLane = 0xfd1e;
  static const int f32x4ExtractLane = 0xfd1f;
  static const int f32x4ReplaceLane = 0xfd20;
  static const int f64x2ExtractLane = 0xfd21;
  static const int f64x2ReplaceLane = 0xfd22;
  static const int i8x16Eq = 0xfd23;
  static const int i8x16Ne = 0xfd24;
  static const int i8x16LtS = 0xfd25;
  static const int i8x16LtU = 0xfd26;
  static const int i8x16GtS = 0xfd27;
  static const int i8x16GtU = 0xfd28;
  static const int i8x16LeS = 0xfd29;
  static const int i8x16LeU = 0xfd2a;
  static const int i8x16GeS = 0xfd2b;
  static const int i8x16GeU = 0xfd2c;
  static const int i16x8Eq = 0xfd2d;
  static const int i16x8Ne = 0xfd2e;
  static const int i16x8LtS = 0xfd2f;
  static const int i16x8LtU = 0xfd30;
  static const int i16x8GtS = 0xfd31;
  static const int i16x8GtU = 0xfd32;
  static const int i16x8LeS = 0xfd33;
  static const int i16x8LeU = 0xfd34;
  static const int i16x8GeS = 0xfd35;
  static const int i16x8GeU = 0xfd36;
  static const int i32x4Eq = 0xfd37;
  static const int i32x4Ne = 0xfd38;
  static const int i32x4LtS = 0xfd39;
  static const int i32x4LtU = 0xfd3a;
  static const int i32x4GtS = 0xfd3b;
  static const int i32x4GtU = 0xfd3c;
  static const int i32x4LeS = 0xfd3d;
  static const int i32x4LeU = 0xfd3e;
  static const int i32x4GeS = 0xfd3f;
  static const int i32x4GeU = 0xfd40;
  static const int f32x4Eq = 0xfd41;
  static const int f32x4Ne = 0xfd42;
  static const int f32x4Lt = 0xfd43;
  static const int f32x4Gt = 0xfd44;
  static const int f32x4Le = 0xfd45;
  static const int f32x4Ge = 0xfd46;
  static const int f64x2Eq = 0xfd47;
  static const int f64x2Ne = 0xfd48;
  static const int f64x2Lt = 0xfd49;
  static const int f64x2Gt = 0xfd4a;
  static const int f64x2Le = 0xfd4b;
  static const int f64x2Ge = 0xfd4c;
  static const int v128Not = 0xfd4d;
  static const int v128And = 0xfd4e;
  static const int v128Andnot = 0xfd4f;
  static const int v128Or = 0xfd50;
  static const int v128Xor = 0xfd51;
  static const int v128Bitselect = 0xfd52;
  static const int v128AnyTrue = 0xfd53;
  static const int v128Load8Lane = 0xfd54;
  static const int v128Load16Lane = 0xfd55;
  static const int v128Load32Lane = 0xfd56;
  static const int v128Load64Lane = 0xfd57;
  static const int v128Store8Lane = 0xfd58;
  static const int v128Store16Lane = 0xfd59;
  static const int v128Store32Lane = 0xfd5a;
  static const int v128Store64Lane = 0xfd5b;
  static const int v128Load32Zero = 0xfd5c;
  static const int v128Load64Zero = 0xfd5d;
  static const int f32x4DemoteF64x2Zero = 0xfd5e;
  static const int f64x2PromoteLowF32x4 = 0xfd5f;
  static const int i8x16Abs = 0xfd60;
  static const int i8x16Neg = 0xfd61;
  static const int i8x16Popcnt = 0xfd62;
  static const int i8x16AllTrue = 0xfd63;
  static const int i8x16Bitmask = 0xfd64;
  static const int i8x16NarrowI16x8S = 0xfd65;
  static const int i8x16NarrowI16x8U = 0xfd66;
  static const int f32x4Ceil = 0xfd67;
  static const int f32x4Floor = 0xfd68;
  static const int f32x4Trunc = 0xfd69;
  static const int f32x4Nearest = 0xfd6a;
  static const int i8x16Shl = 0xfd6b;
  static const int i8x16ShrS = 0xfd6c;
  static const int i8x16ShrU = 0xfd6d;
  static const int i8x16Add = 0xfd6e;
  static const int i8x16AddSatS = 0xfd6f;
  static const int i8x16AddSatU = 0xfd70;
  static const int i8x16Sub = 0xfd71;
  static const int i8x16SubSatS = 0xfd72;
  static const int i8x16SubSatU = 0xfd73;
  static const int f64x2Ceil = 0xfd74;
  static const int f64x2Floor = 0xfd75;
  static const int i8x16MinS = 0xfd76;
  static const int i8x16MinU = 0xfd77;
  static const int i8x16MaxS = 0xfd78;
  static const int i8x16MaxU = 0xfd79;
  static const int f64x2Trunc = 0xfd7a;
  static const int i8x16AvgrU = 0xfd7b;
  static const int i16x8ExtAddPairwiseI8x16S = 0xfd7c;
  static const int i16x8ExtAddPairwiseI8x16U = 0xfd7d;
  static const int i32x4ExtAddPairwiseI16x8S = 0xfd7e;
  static const int i32x4ExtAddPairwiseI16x8U = 0xfd7f;
  static const int i16x8Abs = 0xfd80;
  static const int i16x8Neg = 0xfd81;
  static const int i16x8Q15MulrSatS = 0xfd82;
  static const int i16x8AllTrue = 0xfd83;
  static const int i16x8Bitmask = 0xfd84;
  static const int i16x8NarrowI32x4S = 0xfd85;
  static const int i16x8NarrowI32x4U = 0xfd86;
  static const int i16x8ExtendLowI8x16S = 0xfd87;
  static const int i16x8ExtendHighI8x16U = 0xfd8a;
  static const int i16x8Shl = 0xfd8b;
  static const int i16x8ExtendHighI8x16S = 0xfd88;
  static const int i16x8ExtendLowI8x16U = 0xfd89;
  static const int i16x8ShrS = 0xfd8c;
  static const int i16x8ShrU = 0xfd8d;
  static const int i16x8Add = 0xfd8e;
  static const int i16x8AddSatS = 0xfd8f;
  static const int i16x8AddSatU = 0xfd90;
  static const int i16x8Sub = 0xfd91;
  static const int i16x8SubSatS = 0xfd92;
  static const int i16x8SubSatU = 0xfd93;
  static const int f64x2Nearest = 0xfd94;
  static const int i16x8Mul = 0xfd95;
  static const int i16x8MinS = 0xfd96;
  static const int i16x8MinU = 0xfd97;
  static const int i16x8MaxS = 0xfd98;
  static const int i16x8MaxU = 0xfd99;
  static const int i16x8AvgrU = 0xfd9b;
  static const int i16x8ExtmulLowI8x16S = 0xfd9c;
  static const int i16x8ExtmulHighI8x16S = 0xfd9d;
  static const int i16x8ExtmulLowI8x16U = 0xfd9e;
  static const int i16x8ExtmulHighI8x16U = 0xfd9f;
  static const int i32x4Abs = 0xfda0;
  static const int i32x4Neg = 0xfda1;
  static const int i32x4AllTrue = 0xfda3;
  static const int i32x4Bitmask = 0xfda4;
  static const int i32x4ExtendLowI16x8S = 0xfda7;
  static const int i32x4ExtendHighI16x8S = 0xfda8;
  static const int i32x4ExtendLowI16x8U = 0xfda9;
  static const int i32x4ExtendHighI16x8U = 0xfdaa;
  static const int i32x4Shl = 0xfdab;
  static const int i32x4ShrS = 0xfdac;
  static const int i32x4ShrU = 0xfdad;
  static const int i32x4Add = 0xfdae;
  static const int i32x4Sub = 0xfdb1;
  static const int i32x4Mul = 0xfdb5;
  static const int i32x4MinS = 0xfdb6;
  static const int i32x4MinU = 0xfdb7;
  static const int i32x4MaxS = 0xfdb8;
  static const int i32x4MaxU = 0xfdb9;
  static const int i32x4DotI16x8S = 0xfdba;
  static const int i32x4ExtmulLowI16x8S = 0xfdbc;
  static const int i32x4ExtmulHighI16x8S = 0xfdbd;
  static const int i32x4ExtmulLowI16x8U = 0xfdbe;
  static const int i32x4ExtmulHighI16x8U = 0xfdbf;
  static const int i64x2Abs = 0xfdc0;
  static const int i64x2Neg = 0xfdc1;
  static const int i64x2AllTrue = 0xfdc3;
  static const int i64x2Bitmask = 0xfdc4;
  static const int i64x2ExtendLowI32x4S = 0xfdc7;
  static const int i64x2ExtendHighI32x4S = 0xfdc8;
  static const int i64x2ExtendLowI32x4U = 0xfdc9;
  static const int i64x2ExtendHighI32x4U = 0xfdca;
  static const int i64x2Shl = 0xfdcb;
  static const int i64x2ShrS = 0xfdcc;
  static const int i64x2ShrU = 0xfdcd;
  static const int i64x2Add = 0xfdce;
  static const int i64x2Sub = 0xfdd1;
  static const int i64x2Mul = 0xfdd5;
  static const int i64x2Eq = 0xfdd6;
  static const int i64x2Ne = 0xfdd7;
  static const int i64x2LtS = 0xfdd8;
  static const int i64x2GtS = 0xfdd9;
  static const int i64x2LeS = 0xfdda;
  static const int i64x2GeS = 0xfddb;
  static const int i64x2ExtmulLowI32x4S = 0xfddc;
  static const int i64x2ExtmulHighI32x4S = 0xfddd;
  static const int i64x2ExtmulLowI32x4U = 0xfdde;
  static const int i64x2ExtmulHighI32x4U = 0xfddf;
  static const int f32x4Abs = 0xfde0;
  static const int f32x4Neg = 0xfde1;
  static const int f32x4Sqrt = 0xfde3;
  static const int f32x4Add = 0xfde4;
  static const int f32x4Sub = 0xfde5;
  static const int f32x4Mul = 0xfde6;
  static const int f32x4Div = 0xfde7;
  static const int f32x4Min = 0xfde8;
  static const int f32x4Max = 0xfde9;
  static const int f32x4Pmin = 0xfdea;
  static const int f32x4Pmax = 0xfdeb;
  static const int f64x2Add = 0xfdf0;
  static const int f64x2Sub = 0xfdf1;
  static const int f64x2Mul = 0xfdf2;
  static const int f64x2Div = 0xfdf3;
  static const int f64x2Min = 0xfdf4;
  static const int f64x2Max = 0xfdf5;
  static const int f64x2Pmin = 0xfdf6;
  static const int f64x2Pmax = 0xfdf7;
  static const int f64x2Abs = 0xfdec;
  static const int f64x2Neg = 0xfded;
  static const int f64x2Sqrt = 0xfdef;
  static const int i32x4TruncSatF32x4S = 0xfdf8;
  static const int i32x4TruncSatF32x4U = 0xfdf9;
  static const int f32x4ConvertI32x4S = 0xfdfa;
  static const int f32x4ConvertI32x4U = 0xfdfb;
  static const int i32x4TruncSatF64x2SZero = 0xfdfc;
  static const int i32x4TruncSatF64x2UZero = 0xfdfd;
  static const int f64x2ConvertLowI32x4S = 0xfdfe;
  static const int f64x2ConvertLowI32x4U = 0xfdff;
  // 0xFD sub-opcodes >= 0x100 are encoded as (0xFD0000 | subopcode)
  // to avoid collisions with the legacy (0xFD00 | subopcode) encoding.
  static const int i8x16RelaxedSwizzle = 0xfd0100;
  static const int i32x4RelaxedTruncF32x4S = 0xfd0101;
  static const int i32x4RelaxedTruncF32x4U = 0xfd0102;
  static const int i32x4RelaxedTruncF64x2SZero = 0xfd0103;
  static const int i32x4RelaxedTruncF64x2UZero = 0xfd0104;
  static const int f32x4RelaxedMadd = 0xfd0105;
  static const int f32x4RelaxedNmadd = 0xfd0106;
  static const int f64x2RelaxedMadd = 0xfd0107;
  static const int f64x2RelaxedNmadd = 0xfd0108;
  static const int i8x16RelaxedLaneselect = 0xfd0109;
  static const int i16x8RelaxedLaneselect = 0xfd010a;
  static const int i32x4RelaxedLaneselect = 0xfd010b;
  static const int i64x2RelaxedLaneselect = 0xfd010c;
  static const int f32x4RelaxedMin = 0xfd010d;
  static const int f32x4RelaxedMax = 0xfd010e;
  static const int f64x2RelaxedMin = 0xfd010f;
  static const int f64x2RelaxedMax = 0xfd0110;
  static const int i16x8RelaxedQ15mulrS = 0xfd0111;
  static const int i16x8RelaxedDotI8x16I7x16S = 0xfd0112;
  static const int i32x4RelaxedDotI8x16I7x16AddS = 0xfd0113;

  // 0xFC prefixed pseudo-opcodes encoded as (0xFC00 | subopcode)
  static const int i32TruncSatF32S = 0xfc00;
  static const int i32TruncSatF32U = 0xfc01;
  static const int i32TruncSatF64S = 0xfc02;
  static const int i32TruncSatF64U = 0xfc03;
  static const int i64TruncSatF32S = 0xfc04;
  static const int i64TruncSatF32U = 0xfc05;
  static const int i64TruncSatF64S = 0xfc06;
  static const int i64TruncSatF64U = 0xfc07;
  static const int memoryInit = 0xfc08;
  static const int dataDrop = 0xfc09;
  static const int memoryCopy = 0xfc0a;
  static const int memoryFill = 0xfc0b;
  static const int tableInit = 0xfc0c;
  static const int elemDrop = 0xfc0d;
  static const int tableCopy = 0xfc0e;
  static const int tableGrow = 0xfc0f;
  static const int tableSize = 0xfc10;
  static const int tableFill = 0xfc11;
  static const int i64Add128 = 0xfc13;
  static const int i64Sub128 = 0xfc14;
  static const int i64MulWideS = 0xfc15;
  static const int i64MulWideU = 0xfc16;

  // 0xFB prefixed pseudo-opcodes encoded as (0xFB00 | subopcode)
  static const int structNew = 0xfb00;
  static const int structNewDefault = 0xfb01;
  static const int structGet = 0xfb02;
  static const int structGetS = 0xfb03;
  static const int structGetU = 0xfb04;
  static const int structSet = 0xfb05;
  static const int arrayNew = 0xfb06;
  static const int arrayNewDefault = 0xfb07;
  static const int arrayNewFixed = 0xfb08;
  static const int arrayNewData = 0xfb09;
  static const int arrayNewElem = 0xfb0a;
  static const int arrayGet = 0xfb0b;
  static const int arrayGetS = 0xfb0c;
  static const int arrayGetU = 0xfb0d;
  static const int arraySet = 0xfb0e;
  static const int arrayLen = 0xfb0f;
  static const int arrayFill = 0xfb10;
  static const int arrayCopy = 0xfb11;
  static const int arrayInitData = 0xfb12;
  static const int arrayInitElem = 0xfb13;
  static const int refTest = 0xfb14;
  static const int refTestNullable = 0xfb15;
  static const int refCast = 0xfb16;
  static const int refCastNullable = 0xfb17;
  static const int brOnCast = 0xfb18;
  static const int brOnCastFail = 0xfb19;
  static const int anyConvertExtern = 0xfb1a;
  static const int externConvertAny = 0xfb1b;
  static const int refI31 = 0xfb1c;
  static const int i31GetS = 0xfb1d;
  static const int i31GetU = 0xfb1e;
  static const int structNewDesc = 0xfb20;
  static const int structNewDefaultDesc = 0xfb21;
  static const int refGetDesc = 0xfb22;
  static const int refCastDesc = 0xfb23;
  static const int refCastDescEq = 0xfb24;
  static const int brOnCastDescEq = 0xfb25;
  static const int brOnCastDescEqFail = 0xfb26;

  // 0xFE prefixed pseudo-opcodes encoded as (0xFE00 | subopcode)
  static const int memoryAtomicNotify = 0xfe00;
  static const int memoryAtomicWait32 = 0xfe01;
  static const int memoryAtomicWait64 = 0xfe02;
  static const int atomicFence = 0xfe03;

  static const int i32AtomicLoad = 0xfe10;
  static const int i64AtomicLoad = 0xfe11;
  static const int i32AtomicLoad8U = 0xfe12;
  static const int i32AtomicLoad16U = 0xfe13;
  static const int i64AtomicLoad8U = 0xfe14;
  static const int i64AtomicLoad16U = 0xfe15;
  static const int i64AtomicLoad32U = 0xfe16;

  static const int i32AtomicStore = 0xfe17;
  static const int i64AtomicStore = 0xfe18;
  static const int i32AtomicStore8 = 0xfe19;
  static const int i32AtomicStore16 = 0xfe1a;
  static const int i64AtomicStore8 = 0xfe1b;
  static const int i64AtomicStore16 = 0xfe1c;
  static const int i64AtomicStore32 = 0xfe1d;

  static const int i32AtomicRmwAdd = 0xfe1e;
  static const int i64AtomicRmwAdd = 0xfe1f;
  static const int i32AtomicRmw8AddU = 0xfe20;
  static const int i32AtomicRmw16AddU = 0xfe21;
  static const int i64AtomicRmw8AddU = 0xfe22;
  static const int i64AtomicRmw16AddU = 0xfe23;
  static const int i64AtomicRmw32AddU = 0xfe24;

  static const int i32AtomicRmwSub = 0xfe25;
  static const int i64AtomicRmwSub = 0xfe26;
  static const int i32AtomicRmw8SubU = 0xfe27;
  static const int i32AtomicRmw16SubU = 0xfe28;
  static const int i64AtomicRmw8SubU = 0xfe29;
  static const int i64AtomicRmw16SubU = 0xfe2a;
  static const int i64AtomicRmw32SubU = 0xfe2b;

  static const int i32AtomicRmwAnd = 0xfe2c;
  static const int i64AtomicRmwAnd = 0xfe2d;
  static const int i32AtomicRmw8AndU = 0xfe2e;
  static const int i32AtomicRmw16AndU = 0xfe2f;
  static const int i64AtomicRmw8AndU = 0xfe30;
  static const int i64AtomicRmw16AndU = 0xfe31;
  static const int i64AtomicRmw32AndU = 0xfe32;

  static const int i32AtomicRmwOr = 0xfe33;
  static const int i64AtomicRmwOr = 0xfe34;
  static const int i32AtomicRmw8OrU = 0xfe35;
  static const int i32AtomicRmw16OrU = 0xfe36;
  static const int i64AtomicRmw8OrU = 0xfe37;
  static const int i64AtomicRmw16OrU = 0xfe38;
  static const int i64AtomicRmw32OrU = 0xfe39;

  static const int i32AtomicRmwXor = 0xfe3a;
  static const int i64AtomicRmwXor = 0xfe3b;
  static const int i32AtomicRmw8XorU = 0xfe3c;
  static const int i32AtomicRmw16XorU = 0xfe3d;
  static const int i64AtomicRmw8XorU = 0xfe3e;
  static const int i64AtomicRmw16XorU = 0xfe3f;
  static const int i64AtomicRmw32XorU = 0xfe40;

  static const int i32AtomicRmwXchg = 0xfe41;
  static const int i64AtomicRmwXchg = 0xfe42;
  static const int i32AtomicRmw8XchgU = 0xfe43;
  static const int i32AtomicRmw16XchgU = 0xfe44;
  static const int i64AtomicRmw8XchgU = 0xfe45;
  static const int i64AtomicRmw16XchgU = 0xfe46;
  static const int i64AtomicRmw32XchgU = 0xfe47;

  static const int i32AtomicRmwCmpxchg = 0xfe48;
  static const int i64AtomicRmwCmpxchg = 0xfe49;
  static const int i32AtomicRmw8CmpxchgU = 0xfe4a;
  static const int i32AtomicRmw16CmpxchgU = 0xfe4b;
  static const int i64AtomicRmw8CmpxchgU = 0xfe4c;
  static const int i64AtomicRmw16CmpxchgU = 0xfe4d;
  static const int i64AtomicRmw32CmpxchgU = 0xfe4e;
}
