// SplatNet 3 -> Firebolt response adapter.
//
// Runs inside a bare JavaScriptCore context: pure ES2020 with no browser or Node globals
// (no base64, text decoding, URL, hashing, logging, networking or timers).
// Errors are always `ADAPTER_ERR:<CODE>` and never contain payload data.
(function () {
  "use strict";

  const SCHEMA_VERSION = 1;
  const ADAPTER_VERSION = "1.0.0";

  const QUERY_HASHES = Object.freeze({
    CoopRecordQuery: "56f989a59643642e0799c90d3f6d0457f5f5f72d4444dfae87043c4a23d13043",
    CoopHistoryQuery: "0f8c33970a425683bb1bdecca50a0ca4fb3c3641c0b2a1237aedfde9c0cb2b8f",
    CoopHistoryDetailQuery: "f2d55873a9281213ae27edc171e2b19131b3021a2ae263757543cdd3bf015cc8",
    WeaponRecordQuery: "974fad8a1275b415c3386aa212b07eddc3f6582686e4fef286ec4043cdf17135",
  });

  // Regular Salmonids in ascending ID order. Kings (23, 24, 25, 30) are not part of the boss arrays.
  const ENEMY_IDS = Object.freeze([4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 17, 20]);

  const LIMITS = Object.freeze({
    historyGroups: 1000,
    resultsPerSchedule: 500,
    totalResultsInBatch: 1000,
    waveResults: 10,
    memberResults: 8,
    enemyResults: 64,
    weapons: 16,
    badges: 16,
    stageRecords: 1000,
    enemyRecords: 256,
    waveSpecialWeapons: 64,
    graphQLErrors: 64,
    idLength: 1024,
  });

  const MIN_BUDGET_MS = 500;
  const MAX_BUDGET_MS = 14000;
  const DEFAULT_BUDGET_MS = 4000;
  const DEFAULT_RESULTS_BUDGET_MS = 12000;

  // Main weapon image hash -> weapon ID.
  const WEAPON_HASH_TO_ID = Object.freeze({
    "a23d035e2f37c502e85b6065ba777d93f42d6ca7017ed029baac6db512e3e17f": -999, // Dummy
    "9d7272733ae2f2282938da17d69f13419a935eef42239132a02fcf37d8678f10": -2, // RandomGold
    "473fffb2442075078d8bb7125744905abdeae651b6a5b7453ae295582e45f7d1": -1, // RandomGreen
    "6e58a0747ab899badcb6f351512c6034e0a49bd6453281f32c7f550a2132fd65": 0, // ShooterShort
    "8e134a80cd54f4235329493afd43ff754b367a65e460facfcca862b174754b0e": 10, // ShooterFirst
    "25e98eaba1e17308db191b740d9b89e6a977bfcd37c8dc1d65883731c0c72609": 20, // ShooterPrecision
    "5ec00bcf96c7a3f731d7a2e67f60f802f33d22f07177b94d5905f471b08b629f": 30, // ShooterBlaze
    "e3874d7d504acf89488ad7f68d29a348caea1a41cd43bd9a272069b0c0466570": 40, // ShooterNormal
    "01e8399a3c56707b6e9f7500d3d583ba1d400eec06449d8fe047cda1956a4ccc": 50, // ShooterGravity
    "e6dbf73aa6ff9d1feb61fcabadb2d31e08b228a9736b4f5d8a5baeab9b493255": 60, // ShooterQuickMiddle
    "5607f7014bbc7339feeb67218c05ef19c7a466152b1bd056a899b955127ea433": 70, // ShooterExpert
    "fe2b351799aa48fcb48154299ff0ccf0b0413fc291ffc49456e93db29d2f1db5": 80, // ShooterHeavy
    "035920eb9428955c25aecb8a56c2b1b58f3e322af3657d921db1778de4b80c59": 90, // ShooterLong
    "8034dd1acde77c1a2df32197c12faa5ba1d65b43d008edd1b40f16fa8d106944": 100, // ShooterQuickLong
    "10d4a1584d1428cb164ddfbc5febc9b1e77fd05e2e9ed9de851838a94d202c15": 200, // BlasterShort
    "29ccca01285a04f42dc15911f3cd1ee940f9ca0e94c75ba07378828afb3165c0": 210, // BlasterMiddle
    "0d2963b386b6da598b8da1087eab3f48b99256e2e6a20fc8bbe53b34579fb338": 220, // BlasterLong
    "be8ba95bd3017a83876e7f769ee37ee459ee4b2d6eca03fceeb058c510adbb61": 230, // BlasterLightShort
    "0a929d514403d07e1543e638141ebace947ffd539f5f766b42f4d6577d40d7b8": 240, // BlasterLight
    "954a5ea059f841fa5f1cd2596bb32f23b3d3b03fc3fa7972077bdbafe6051215": 250, // BlasterLightLong
    "3f8b7fb5cfa592fd251fe4f5707465e539ed79b8d4ae17df75198fbabec2e88f": 260, // BlasterPrecision
    "96833fc0f74242cd2bc73b241aab8a00d499ce9f6557722ef6503e12af8979f4": 300, // ShooterTripleQuick
    "418d75d9ca0304922f06eff539c511238b143ef8331969e20d54a9560df57d5a": 310, // ShooterTripleMiddle
    "db9f2ff8fab9f74c05c7589d43f132eacbff94154dcc20e09c864fced36d4d95": 400, // ShooterFlash
    "29358fd25b6ad1ba9e99f5721f0248af8bde7f1f757d00cbbc7a8a6be02a880d": 1000, // RollerCompact
    "536b28d9dd9fc6633a4bea4a141d63942a0ba3470fc504e5b0d02ee408798a87": 1010, // RollerNormal
    "18fdddee9c918842f076c10f12e46d891aca302d2677bf968ee2fe4e65b831a8": 1020, // RollerHeavy
    "8351e99589f03f49b5d681d36b083aaffd9c486a0558ab957ac44b0db0bb58bb": 1030, // RollerHunter
    "137559b59547c853e04c6cc8239cff648d2f6b297edb15d45504fae91dfc9765": 1040, // RollerWide
    "260428edbf919f5c9e8c8517516d6a7a8133cf7348d216768ab4fb9434053f08": 1100, // BrushMini
    "ce0bb38588e497586a60f16e0aca914f181f42be29953742fd4a55a97e2ebd22": 1110, // BrushNormal
    "c1f1f56982bd7d28714615a69da6e33c5157ec22b1c62092ec8d60a67b6b29ef": 1120, // BrushHeavy
    "0cdd6036a6677d68bf28e1014b09a6f5a043e969027e532cd008049baace6527": 2000, // ChargerQuick
    "3f99800b569e286305669b7ab28dc3ff0f0b1b015600569d5ac30ab8a97047a0": 2010, // ChargerNormal
    "ed294b2c7b3111988d577d7efddb9e5e475efc5e0932e5416efedc41fd98eb04": 2030, // ChargerLong
    "9c71334ea792864a00531040e0d05a183512e11277fd1fa681170874ba039268": 2050, // ChargerLight
    "2b349390a464710982d7e1496130898e7b5a66c301aa44fc9e19332d42e360ad": 2060, // ChargerKeeper
    "082489b182fbbabddde40831dac5867d6acc4778b6a38d8f5c8d445455d638eb": 2070, // ChargerPencil
    "4a8bf6b4ad3b2942728bbd270bf64d5848b64f3c843a3b12ef83c0ebb5de1b3d": 3000, // SlosherStrong
    "f3dbd98d5b0e89f7be7eff25a5c63a06045fe64d8ffd5886e79c855e16791563": 3010, // SlosherDiffusion
    "bd2eca9a7b4109c1d96e804c74aaf2ca525011e1348d0b312fe4f034e35e5d4c": 3020, // SlosherLauncher
    "0199e455872acba1ab8ef0040eca7f41afca48c1f9ad2c5d274323d6dbc49133": 3030, // SlosherBathtub
    "1e32f5e1e65793585f6423e4fcae1a146a79d2a09e6e15575015af8a2032a4fe": 3040, // SlosherWashtub
    "1cf241ee28b282db23d25f1cce3d586151b9b67f4ba20cf5e2e74c82e988c352": 3050, // SlosherDouble
    "32dbc48e000d5d2015468e1dafc05e7c24581a73e54e758af0c8b9e2db3db550": 4000, // SpinnerQuick
    "fd06f01742a3b25ac57941150b3b81d56633831902f2da1f19a6244f2d8dd6fd": 4010, // SpinnerStandard
    "34fe0401b6f6a0b09839696fc820ece9570a9d56e3a746b65f0604dec91a9920": 4020, // SpinnerHyper
    "206dbf3b5dfc9962b6a783acf68a856f0c8fbf0c56257c2ca5c25d63198dd6e1": 4030, // SpinnerDownpour
    "be4316928f4b031b470ec2cc2c48fb922a303c882802e32d7fa802249edaa212": 4040, // SpinnerSerein
    "7f0192b8786a6fa7d5ed993022b1667de2fd90dadd8d34a3a7dff9578d34fa0a": 4050, // SpinnerHyperShort
    "f1c8fc32bd90fc9258dc17e9f9bcfd5e6498f6e283709bf1896b78193b8e39e9": 5000, // ManeuverShort
    "b43978029ea582de3aca34549cafd810df20082b94104634093392e11e30d9bd": 5010, // ManeuverNormal
    "802d3d501738c620b4f709203ccad343490bd3340b2fda21eb38a362320dc6ed": 5020, // ManeuverGallon
    "b8f50833f99b0db251dc1812e5d13df09b393635b9b6bd684525112cbb38e5e4": 5030, // ManeuverDual
    "e68609e51d30dfb13e1ea996e46995ed1f7cf561caef0fe96314966d0a039109": 5040, // ManeuverStepper
    "d6d8c3bce9bd3934a5900642cb6f87c7e340e39cccfde1f8f28ce17e3a1769b0": 5050, // ManeuverLong
    "15d101d0d11acbb8159e2701282879f2617d90c8573fd2f2239807721ff54ca4": 6000, // ShelterNormal
    "a7b1903741696c0ebeda76c9e16fa0a81ae4e37f5331ad6282fc2be1ae1c1c59": 6010, // ShelterWide
    "7508ba286e5ac5befe63daea807ab54996c3f0ef3577be9ab5d2827c49dedd75": 6020, // ShelterCompact
    "1e62c90d72a8c11a91ca85be6fe6a3042514e1d77bd01ed65c22ef8e7256809a": 6030, // ShelterFocus
    "676d9f49276f171a93ac06646c0fbdfbeb8c3d0284a057aee306404a6034ffef": 7010, // StringerNormal
    "9baac6cc774d0e6f2ac8f6e217d700e6f1f47320130598c5f1e922210ccdcc89": 7020, // StringerShort
    "14e5480dcebea47ee9843a1fe5e21f468f0ebc4dbaef04df4ff7930edddd2dac": 7030, // StringerExplosion
    "ddd2a4258a70cdaf8a1dbc0ded024db497445d71f950fe7645fa8c69a178a082": 8000, // SaberNormal
    "3aa72d418643038a9e3248af734b0d6a0bf3d3bf9793d75912b1b959f93c2258": 8010, // SaberLite
    "7175449ebf69cd8c6125538e08682750b71f39403dc0ca336d58c64a48c4cc18": 8020, // SaberHeavy
    "0962405d6aecff4a075c46e895c42984e33b26c4b2b4b25c5058366db3c35ba4": 20900, // BlasterBear
    "ea9dd38bbce1cd8b879f59b5afc97a47d79cd413ad8d2fcbb504a2ac8f01036e": 21900, // RollerBear
    "5cc158250a207241f51d767a47bbb6139fe1c4fb652cc182b73aac93baa659c5": 22900, // ChargerBear
    "bf89bcf3d3a51badd78b436266e6b7927d99ac386e083023df3551da6b39e412": 23900, // SlosherBear
    "411abcfee82b63a97af1613885b90daa449f4a847eff6c1d7f093b705040a9f0": 25900, // ManeuverBear
    "3380019464e3111a0f40e633be25f73ad34ec1844d2dc7852a349b29b238932b": 26900, // ShelterBear
    "36e03d8d1e6bc4f7449c5450f4410c6c8449cde0548797d22ab641cd488d2060": 27900, // StringerBear
    "480bc1dfb0beed1ce4625a6a6b035e4bac711de019bb9b0e5125e4e7e39e0719": 28900, // SaberBear
  });

  // MARK: Errors

  const ERROR_PREFIX = "ADAPTER_ERR:";

  function fail(code) {
    throw new Error(ERROR_PREFIX + code);
  }

  function checkDeadline(deadline) {
    if (Date.now() > deadline) {
      fail("DEADLINE_EXCEEDED");
    }
  }

  // MARK: Value checks

  function isObject(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value);
  }

  function requireObject(value) {
    return isObject(value) ? value : fail("INVALID_SCHEMA");
  }

  function requireArray(value, limit) {
    if (!Array.isArray(value)) {
      fail("INVALID_SCHEMA");
    }
    if (value.length > limit) {
      fail("LIMIT_EXCEEDED");
    }
    return value;
  }

  function requireInt(value, min) {
    return Number.isSafeInteger(value) && value >= min ? value : fail("INVALID_SCHEMA");
  }

  function requireCount(value) {
    return requireInt(value, 0);
  }

  function optionalCount(value) {
    return value === null || value === undefined ? null : requireCount(value);
  }

  function requireNumber(value) {
    return typeof value === "number" && Number.isFinite(value) ? value : fail("INVALID_SCHEMA");
  }

  function requireNonNegative(value) {
    return requireNumber(value) >= 0 ? value : fail("INVALID_SCHEMA");
  }

  function requireNonEmptyString(value) {
    const text = sanitizeString(value);
    return text.length > 0 ? text : fail("INVALID_SCHEMA");
  }

  // MARK: Text

  /** Replaces unpaired surrogates with U+FFFD. Swift's JSON decoder rejects them. */
  function sanitizeString(value) {
    if (typeof value !== "string") {
      fail("INVALID_SCHEMA");
    }
    let output = "";
    let start = 0;
    for (let i = 0; i < value.length; i += 1) {
      const unit = value.charCodeAt(i);
      if (unit < 0xd800 || unit > 0xdfff) {
        continue;
      }
      if (unit <= 0xdbff && i + 1 < value.length) {
        const next = value.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          i += 1;
          continue;
        }
      }
      output += value.slice(start, i) + "\ufffd";
      start = i + 1;
    }
    return start === 0 ? value : output + value.slice(start);
  }

  function utf8Encode(value) {
    const text = sanitizeString(value);
    const bytes = new Uint8Array(text.length * 3);
    let length = 0;
    for (let i = 0; i < text.length; i += 1) {
      const code = text.codePointAt(i);
      if (code < 0x80) {
        bytes[length++] = code;
      } else if (code < 0x800) {
        bytes[length++] = 0xc0 | (code >> 6);
        bytes[length++] = 0x80 | (code & 0x3f);
      } else if (code < 0x10000) {
        bytes[length++] = 0xe0 | (code >> 12);
        bytes[length++] = 0x80 | ((code >> 6) & 0x3f);
        bytes[length++] = 0x80 | (code & 0x3f);
      } else {
        bytes[length++] = 0xf0 | (code >> 18);
        bytes[length++] = 0x80 | ((code >> 12) & 0x3f);
        bytes[length++] = 0x80 | ((code >> 6) & 0x3f);
        bytes[length++] = 0x80 | (code & 0x3f);
        i += 1;
      }
    }
    return bytes.subarray(0, length);
  }

  /** Strict UTF-8: rejects overlong forms, surrogates, truncation and values above U+10FFFF. */
  function utf8Decode(bytes) {
    let output = "";
    let i = 0;
    while (i < bytes.length) {
      const lead = bytes[i];
      i += 1;
      if (lead < 0x80) {
        output += String.fromCharCode(lead);
        continue;
      }
      let extra;
      let code;
      let min;
      if (lead >= 0xc2 && lead <= 0xdf) {
        extra = 1;
        code = lead & 0x1f;
        min = 0x80;
      } else if (lead >= 0xe0 && lead <= 0xef) {
        extra = 2;
        code = lead & 0x0f;
        min = 0x800;
      } else if (lead >= 0xf0 && lead <= 0xf4) {
        extra = 3;
        code = lead & 0x07;
        min = 0x10000;
      } else {
        fail("INVALID_ID");
      }
      if (i + extra > bytes.length) {
        fail("INVALID_ID");
      }
      for (let n = 0; n < extra; n += 1) {
        const next = bytes[i];
        i += 1;
        if ((next & 0xc0) !== 0x80) {
          fail("INVALID_ID");
        }
        code = (code << 6) | (next & 0x3f);
      }
      if (code < min || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) {
        fail("INVALID_ID");
      }
      output += String.fromCodePoint(code);
    }
    return output;
  }

  function base64Value(unit) {
    if (unit >= 0x41 && unit <= 0x5a) return unit - 0x41; // A-Z
    if (unit >= 0x61 && unit <= 0x7a) return unit - 0x61 + 26; // a-z
    if (unit >= 0x30 && unit <= 0x39) return unit - 0x30 + 52; // 0-9
    if (unit === 0x2b || unit === 0x2d) return 62; // + -
    if (unit === 0x2f || unit === 0x5f) return 63; // / _
    return fail("INVALID_ID");
  }

  /** Accepts Base64 and Base64URL, with or without padding. */
  function base64DecodeUTF8(value) {
    if (typeof value !== "string" || value.length === 0 || value.length > LIMITS.idLength) {
      fail("INVALID_ID");
    }
    let end = value.length;
    while (end > 0 && value.length - end < 2 && value.charCodeAt(end - 1) === 0x3d) {
      end -= 1;
    }
    if (end % 4 === 1 || (end !== value.length && value.length % 4 !== 0)) {
      fail("INVALID_ID");
    }
    const bytes = new Uint8Array(Math.floor((end * 3) / 4));
    let length = 0;
    let buffer = 0;
    let bits = 0;
    for (let i = 0; i < end; i += 1) {
      buffer = ((buffer << 6) | base64Value(value.charCodeAt(i))) & 0xffff;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes[length++] = (buffer >> bits) & 0xff;
      }
    }
    return utf8Decode(bytes);
  }

  // MARK: MD5 (RFC 1321)

  const MD5_SHIFTS = Object.freeze([
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
  ]);

  // Literal table: deriving it from Math.sin would depend on the engine's precision.
  const MD5_CONSTANTS = Object.freeze([
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
  ]);

  function md5Hex(value) {
    const message = utf8Encode(value);
    const paddedLength = (((message.length + 8) >> 6) + 1) * 64;
    const bytes = new Uint8Array(paddedLength);
    bytes.set(message);
    bytes[message.length] = 0x80;
    const view = new DataView(bytes.buffer);
    view.setUint32(paddedLength - 8, (message.length << 3) >>> 0, true);
    view.setUint32(paddedLength - 4, message.length >>> 29, true);

    let a0 = 0x67452301;
    let b0 = 0xefcdab89 | 0;
    let c0 = 0x98badcfe | 0;
    let d0 = 0x10325476;
    for (let offset = 0; offset < paddedLength; offset += 64) {
      let a = a0;
      let b = b0;
      let c = c0;
      let d = d0;
      for (let i = 0; i < 64; i += 1) {
        let mix;
        let word;
        if (i < 16) {
          mix = (b & c) | (~b & d);
          word = i;
        } else if (i < 32) {
          mix = (d & b) | (~d & c);
          word = (5 * i + 1) % 16;
        } else if (i < 48) {
          mix = b ^ c ^ d;
          word = (3 * i + 5) % 16;
        } else {
          mix = c ^ (b | ~d);
          word = (7 * i) % 16;
        }
        const sum = (a + mix + MD5_CONSTANTS[i] + view.getUint32(offset + word * 4, true)) | 0;
        const shift = MD5_SHIFTS[i];
        a = d;
        d = c;
        c = b;
        b = (b + ((sum << shift) | (sum >>> (32 - shift)))) | 0;
      }
      a0 = (a0 + a) | 0;
      b0 = (b0 + b) | 0;
      c0 = (c0 + c) | 0;
      d0 = (d0 + d) | 0;
    }

    const digest = new DataView(new ArrayBuffer(16));
    [a0, b0, c0, d0].forEach((word, index) => digest.setUint32(index * 4, word, true));
    let hex = "";
    for (let i = 0; i < 16; i += 1) {
      hex += digest.getUint8(i).toString(16).padStart(2, "0");
    }
    return hex;
  }

  // MARK: Dates

  /** Epoch milliseconds of a UTC calendar date, rejecting rollovers such as February 30. */
  function utcMilliseconds(year, month, day, hour, minute, second, millisecond) {
    const ms = Date.UTC(year, month - 1, day, hour, minute, second, millisecond);
    const date = new Date(ms);
    const matches =
      date.getUTCFullYear() === year &&
      date.getUTCMonth() === month - 1 &&
      date.getUTCDate() === day &&
      date.getUTCHours() === hour &&
      date.getUTCMinutes() === minute &&
      date.getUTCSeconds() === second;
    return matches ? ms : fail("INVALID_DATE");
  }

  /** `20240531T123456` (UTC) */
  function parseCompactUTC(value) {
    const m = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})$/.exec(value);
    if (m === null) {
      fail("INVALID_DATE");
    }
    const ms = utcMilliseconds(+m[1], +m[2], +m[3], +m[4], +m[5], +m[6], 0);
    return { iso: new Date(ms).toISOString(), unix: Math.floor(ms / 1000) };
  }

  /** Normalizes an ISO-8601 timestamp with a timezone to `YYYY-MM-DDTHH:mm:ss.sssZ`. */
  function toAtomISO(value) {
    if (value === null || value === undefined) {
      return null;
    }
    const m =
      typeof value === "string"
        ? /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?(Z|([+-])(\d{2}):(\d{2}))$/.exec(value)
        : null;
    if (m === null) {
      fail("INVALID_DATE");
    }
    const millisecond = m[7] === undefined ? 0 : +m[7].padEnd(3, "0").slice(0, 3);
    let ms = utcMilliseconds(+m[1], +m[2], +m[3], +m[4], +m[5], +m[6], millisecond);
    if (m[8] !== "Z") {
      const hours = +m[10];
      const minutes = +m[11];
      if (hours > 23 || minutes > 59) {
        fail("INVALID_DATE");
      }
      ms -= (m[9] === "-" ? -1 : 1) * (hours * 60 + minutes) * 60000;
    }
    const iso = new Date(ms).toISOString();
    return iso.length === 24 ? iso : fail("INVALID_DATE");
  }

  // MARK: Identifiers

  const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

  /** `CoopStage-7` -> 7, `CoopStage--1` -> -1 */
  function decodeRawInt(value) {
    const m = /-(-?\d+)$/.exec(base64DecodeUTF8(value));
    const id = m === null ? NaN : Number(m[1]);
    return Number.isSafeInteger(id) ? id : fail("INVALID_ID");
  }

  function decodeObjectId(value) {
    return decodeRawInt(requireObject(value).id);
  }

  function parseDetailId(value) {
    const m = /^([A-Za-z]+)-([a-z])-([a-z0-9]{20}):([0-9T]{15})_([0-9a-f-]{36})$/.exec(base64DecodeUTF8(value));
    if (m === null) {
      fail("INVALID_ID");
    }
    const uuid = m[5].toLowerCase();
    if (!UUID_PATTERN.test(uuid)) {
      fail("INVALID_ID");
    }
    const { iso, unix } = parseCompactUTC(m[4]);
    return { nplnUserId: m[3], playTime: iso, uuid, unix, compactTime: m[4] };
  }

  /** The player's own NPLN user ID. The embedded play time and UUID must belong to the same result. */
  function parsePlayerId(value, detailId) {
    const m = /^([A-Za-z]+)-([a-z])-([a-z0-9]{20}):([0-9T]{15})_([0-9a-f-]{36}):([a-z])-([a-z0-9]{20})$/.exec(
      base64DecodeUTF8(value)
    );
    if (m === null || m[4] !== detailId.compactTime || m[5].toLowerCase() !== detailId.uuid) {
      fail("INVALID_ID");
    }
    return m[7];
  }

  /** Unknown weapons must throw: falling back to Dummy (-999) would corrupt stored results. */
  function extractWeaponId(weapon) {
    const url = weapon?.image?.url;
    const m = typeof url === "string" ? /\/([a-f0-9]{64})_/.exec(url) : null;
    if (m === null) {
      fail("INVALID_SCHEMA");
    }
    const hash = m[1];
    return Object.prototype.hasOwnProperty.call(WEAPON_HASH_TO_ID, hash)
      ? WEAPON_HASH_TO_ID[hash]
      : fail("UNKNOWN_WEAPON:" + hash);
  }

  function extractWeaponIds(weapons) {
    return requireArray(weapons, LIMITS.weapons).map(extractWeaponId);
  }

  // MARK: GraphQL

  function isPersistedQueryNotFound(error) {
    return (
      error?.extensions?.code === "PERSISTED_QUERY_NOT_FOUND" ||
      (typeof error?.message === "string" && error.message.toLowerCase().includes("persistedquerynotfound"))
    );
  }

  /** Any GraphQL error rejects the payload, even when partial `data` is present. */
  function assertNoGraphQLErrors(payload) {
    if (!isObject(payload)) {
      fail("INVALID_INPUT");
    }
    if (Array.isArray(payload.errors) && payload.errors.length > 0) {
      const persisted = payload.errors.slice(0, LIMITS.graphQLErrors).some(isPersistedQueryNotFound);
      fail(persisted ? "GRAPHQL_PERSISTED_QUERY_NOT_FOUND" : "GRAPHQL_ERROR");
    }
    return requireObject(payload.data);
  }

  // MARK: records

  function transformRecords(raw, deadline) {
    const record = requireObject(assertNoGraphQLErrors(raw).coopRecord);
    const stageRecords = [];
    const enemyRecords = [];

    for (const item of requireArray(record.stageHighestRecords, LIMITS.stageRecords)) {
      checkDeadline(deadline);
      const { coopStage, grade, gradePoint } = requireObject(item);
      if (grade == null || gradePoint == null) {
        continue;
      }
      stageRecords.push({
        stageId: decodeObjectId(coopStage),
        grade: decodeObjectId(grade),
        gradePoint: requireCount(gradePoint),
        startTime: null,
        endTime: null,
        goldenIkuraNum: null,
        rank: null,
        trophy: null,
      });
    }

    // null when the player has no Big Run history. A missing key is a schema change.
    const bigRunEdges =
      record.bigRunRecord === null ? [] : requireObject(requireObject(record.bigRunRecord).records).edges;
    for (const edge of requireArray(bigRunEdges, LIMITS.stageRecords)) {
      checkDeadline(deadline);
      const node = requireObject(requireObject(edge).node);
      if (node.highestGrade == null || node.highestGradePoint == null) {
        continue;
      }
      stageRecords.push({
        stageId: decodeObjectId(node.coopStage),
        grade: decodeObjectId(node.highestGrade),
        gradePoint: requireCount(node.highestGradePoint),
        startTime: toAtomISO(node.startTime),
        endTime: toAtomISO(node.endTime),
        goldenIkuraNum: optionalCount(node.highestJobScore),
        rank: optionalCount(node.rankPercentile),
        trophy: node.trophy == null ? null : sanitizeString(node.trophy),
      });
    }

    for (const source of [record.defeatEnemyRecords, record.defeatBossRecords]) {
      for (const item of requireArray(source, LIMITS.enemyRecords)) {
        checkDeadline(deadline);
        enemyRecords.push({
          enemyId: requireCount(requireObject(requireObject(item).enemy).coopEnemyId),
          count: requireCount(item.defeatCount),
        });
      }
    }
    return { stageRecords, enemyRecords };
  }

  // MARK: Schedules

  /** Must stay identical to the schedule IDs served by `/v3/schedules`. */
  function scheduleId(schedule) {
    return schedule.startTime !== null && schedule.endTime !== null
      ? md5Hex(`${schedule.startTime}:${schedule.endTime}`)
      : md5Hex(`${schedule.mode}-${schedule.rule}-${schedule.stageId}-${schedule.weaponList.join(",")}`);
  }

  function makeSchedule(fields, id) {
    return { id: id ?? scheduleId(fields), ...fields };
  }

  function normalizeSchedule(value) {
    const schedule = requireObject(value);
    const requireWeaponIds = (ids) =>
      requireArray(ids, LIMITS.weapons).map((weaponId) => requireInt(weaponId, Number.MIN_SAFE_INTEGER));
    return makeSchedule(
      {
        startTime: toAtomISO(schedule.startTime),
        endTime: toAtomISO(schedule.endTime),
        mode: requireNonEmptyString(schedule.mode),
        rule: requireNonEmptyString(schedule.rule),
        stageId: requireInt(schedule.stageId, Number.MIN_SAFE_INTEGER),
        bossId: optionalCount(schedule.bossId),
        weaponList: requireWeaponIds(schedule.weaponList),
        rareWeapons: requireWeaponIds(schedule.rareWeapons),
      },
      typeof schedule.id === "string" && schedule.id.length > 0 ? sanitizeString(schedule.id) : null
    );
  }

  // MARK: histories

  function transformHistories(raw, deadline) {
    const coopResult = requireObject(assertNoGraphQLErrors(raw).coopResult);
    const histories = [];
    for (const item of requireArray(requireObject(coopResult.historyGroups).nodes, LIMITS.historyGroups)) {
      checkDeadline(deadline);
      const group = requireObject(item);
      const nodes = requireArray(requireObject(group.historyDetails).nodes, LIMITS.resultsPerSchedule);
      if (nodes.length === 0) {
        continue;
      }
      const first = requireObject(nodes[0]);
      const schedule = makeSchedule({
        startTime: toAtomISO(group.startTime),
        endTime: toAtomISO(group.endTime),
        mode: requireNonEmptyString(group.mode),
        rule: requireNonEmptyString(group.rule),
        stageId: decodeObjectId(first.coopStage),
        bossId: null,
        weaponList: extractWeaponIds(first.weapons),
        rareWeapons: [],
      });
      const results = nodes.map((node) => {
        checkDeadline(deadline);
        const { nplnUserId, playTime, uuid } = parseDetailId(requireObject(node).id);
        return { nplnUserId, playTime, uuid };
      });
      histories.push({ schedule, results });
    }
    return { histories };
  }

  // MARK: results

  function makeEnemyMap(enemyResults) {
    const map = new Map();
    for (const item of requireArray(enemyResults, LIMITS.enemyResults)) {
      const id = decodeObjectId(requireObject(item).enemy);
      if (!map.has(id)) {
        map.set(id, {
          popCount: requireCount(item.popCount),
          teamDefeatCount: requireCount(item.teamDefeatCount),
          defeatCount: requireCount(item.defeatCount),
        });
      }
    }
    return map;
  }

  function enemyCounts(enemyMap, key) {
    return ENEMY_IDS.map((id) => enemyMap.get(id)?.[key] ?? 0);
  }

  function makeNameplate(value) {
    const nameplate = requireObject(value);
    const background = requireObject(nameplate.background);
    const textColor = requireObject(background.textColor);
    return {
      badges: requireArray(nameplate.badges, LIMITS.badges).map((badge) =>
        badge == null ? null : decodeObjectId(badge)
      ),
      background: {
        id: decodeRawInt(background.id),
        textColor: {
          r: requireNumber(textColor.r),
          g: requireNumber(textColor.g),
          b: requireNumber(textColor.b),
          a: requireNumber(textColor.a),
        },
      },
    };
  }

  function specialWeaponId(value) {
    if (value == null) {
      return null;
    }
    const special = requireObject(value);
    return typeof special.weaponId === "number"
      ? requireInt(special.weaponId, Number.MIN_SAFE_INTEGER)
      : decodeRawInt(special.id);
  }

  function makeMember(value, context, isMyself) {
    const { detail, detailId, enemyMap, waveSpecials } = context;
    const result = requireObject(value);
    const player = requireObject(result.player);
    const nplnUserId = parsePlayerId(player.id, detailId);
    const specialId = specialWeaponId(result.specialWeapon);
    return {
      hash: md5Hex(`${detailId.unix}-${detailId.uuid}-${nplnUserId}`),
      nplnUserId,
      isMyself,
      name: sanitizeString(player.name),
      byname: sanitizeString(player.byname),
      nameId: sanitizeString(player.nameId),
      species: requireNonEmptyString(player.species),
      uniform: decodeObjectId(player.uniform),
      nameplate: makeNameplate(player.nameplate),
      weaponList: extractWeaponIds(result.weapons),
      specialId,
      specialCounts: waveSpecials.map((ids) =>
        specialId === null ? 0 : ids.filter((id) => id === specialId).length
      ),
      ikuraNum: requireCount(result.deliverCount),
      goldenIkuraNum: requireCount(result.goldenDeliverCount),
      goldenIkuraAssistNum: requireCount(result.goldenAssistCount),
      helpCount: requireCount(result.rescueCount),
      deadCount: requireCount(result.rescuedCount),
      bossKillCountsTotal: requireCount(result.defeatEnemyCount),
      bossKillCounts: isMyself ? enemyCounts(enemyMap, "defeatCount") : ENEMY_IDS.map(() => null),
      gradeId: isMyself && detail.afterGrade != null ? decodeObjectId(detail.afterGrade) : null,
      gradePoint: isMyself ? optionalCount(detail.afterGradePoint) : null,
      smellMeter: isMyself ? optionalCount(detail.smellMeter) : null,
      jobBonus: isMyself ? optionalCount(detail.jobBonus) : null,
      jobScore: isMyself ? optionalCount(detail.jobScore) : null,
      kumaPoint: isMyself ? optionalCount(detail.jobPoint) : null,
      jobRate: isMyself && detail.jobRate != null ? requireNonNegative(detail.jobRate) : null,
    };
  }

  function makeBossResult(value) {
    if (value == null) {
      return null;
    }
    const { hasDefeatBoss, boss } = requireObject(value);
    if (typeof hasDefeatBoss !== "boolean") {
      fail("INVALID_SCHEMA");
    }
    return { bossId: decodeObjectId(boss), isDefeated: hasDefeatBoss };
  }

  function makeWave(wave, context) {
    const { detailId, resultWave, bossResult, waveCount } = context;
    const id = requireInt(wave.waveNumber, 1);
    let isClear;
    if (bossResult === null) {
      isClear = resultWave === 0 || id < resultWave;
    } else {
      isClear = id < waveCount || bossResult.isDefeated;
    }
    return {
      id,
      hash: md5Hex(`${detailId.unix}-${detailId.uuid}-${id}`),
      waterLevel: requireCount(wave.waterLevel),
      eventType: wave.eventWave == null ? 0 : decodeObjectId(wave.eventWave),
      quotaNum: optionalCount(wave.deliverNorm),
      goldenIkuraNum: optionalCount(wave.teamDeliverCount),
      goldenIkuraPopNum: requireCount(wave.goldenPopCount),
      isClear,
    };
  }

  function makeScale(value) {
    if (value == null) {
      return [null, null, null];
    }
    const scale = requireObject(value);
    return [optionalCount(scale.bronze), optionalCount(scale.silver), optionalCount(scale.gold)];
  }

  function sumOf(items, key) {
    return items.reduce((sum, item) => sum + (item[key] ?? 0), 0);
  }

  function makeResult(raw, schedule) {
    const detail = requireObject(assertNoGraphQLErrors(raw).coopHistoryDetail);
    const detailId = parseDetailId(detail.id);
    if (detail.playedTime != null && toAtomISO(detail.playedTime) !== detailId.playTime) {
      fail("INVALID_DATE");
    }
    const waves = requireArray(detail.waveResults, LIMITS.waveResults).map(requireObject);
    const context = {
      detail,
      detailId,
      enemyMap: makeEnemyMap(detail.enemyResults),
      bossResult: makeBossResult(detail.bossResult),
      // -1 when the shift ended without a result (disconnected)
      resultWave: requireInt(detail.resultWave, -1),
      waveCount: waves.length,
      waveSpecials: waves.map((wave) =>
        requireArray(wave.specialWeapons, LIMITS.waveSpecialWeapons).map(decodeObjectId)
      ),
    };
    const { bossResult, resultWave, enemyMap } = context;
    const myResult = makeMember(detail.myResult, context, true);
    const otherResults = requireArray(detail.memberResults, LIMITS.memberResults).map((member) =>
      makeMember(member, context, false)
    );
    const members = [myResult, ...otherResults];
    const waveDetails = waves.map((wave) => makeWave(wave, context));
    return {
      id: { nplnUserId: detailId.nplnUserId, playTime: detailId.playTime, uuid: detailId.uuid },
      hash: md5Hex(`${detailId.unix}-${detailId.uuid}`),
      playTime: detailId.playTime,
      schedule,
      dangerRate: requireNonNegative(detail.dangerRate),
      scenarioCode: detail.scenarioCode == null ? null : sanitizeString(detail.scenarioCode),
      ikuraNum: sumOf(members, "ikuraNum"),
      goldenIkuraNum: sumOf(waveDetails, "goldenIkuraNum"),
      goldenIkuraAssistNum: sumOf(members, "goldenIkuraAssistNum"),
      scale: makeScale(detail.scale),
      bossCounts: enemyCounts(enemyMap, "popCount"),
      bossKillCounts: enemyCounts(enemyMap, "teamDefeatCount"),
      jobResult: {
        isClear: resultWave === 0,
        failureWave: resultWave === 0 ? null : resultWave,
        bossId: bossResult === null ? null : bossResult.bossId,
        isBossDefeated: bossResult === null ? null : bossResult.isDefeated,
      },
      myResult,
      otherResults,
      waveDetails,
    };
  }

  function transformResults(raw, deadline) {
    if (!isObject(raw)) {
      fail("INVALID_INPUT");
    }
    let total = 0;
    const histories = requireArray(raw.histories, LIMITS.historyGroups).map((item) => {
      checkDeadline(deadline);
      const history = requireObject(item);
      const schedule = normalizeSchedule(history.schedule);
      const details = requireArray(history.results, LIMITS.resultsPerSchedule);
      total += details.length;
      if (total > LIMITS.totalResultsInBatch) {
        fail("LIMIT_EXCEEDED");
      }
      const results = details.map((detail) => {
        checkDeadline(deadline);
        return makeResult(detail, schedule);
      });
      return { schedule, results };
    });
    return { histories };
  }

  // MARK: weapon_records

  function transformWeaponRecords(raw) {
    const { weaponRecords } = assertNoGraphQLErrors(raw);
    return Array.isArray(weaponRecords?.nodes) ? {} : fail("INVALID_SCHEMA");
  }

  // MARK: Entry point

  const ROUTES = new Map([
    ["records", transformRecords],
    ["histories", transformHistories],
    ["results", transformResults],
    ["weapon_records", transformWeaponRecords],
  ]);

  function makeDeadline(route, budgetMs) {
    const fallback = route === "results" ? DEFAULT_RESULTS_BUDGET_MS : DEFAULT_BUDGET_MS;
    const budget = typeof budgetMs === "number" && !Number.isNaN(budgetMs) ? budgetMs : fallback;
    return Date.now() + Math.min(Math.max(budget, MIN_BUDGET_MS), MAX_BUDGET_MS);
  }

  function parseInput(rawJsonString) {
    if (typeof rawJsonString !== "string") {
      fail("INVALID_INPUT");
    }
    try {
      return JSON.parse(rawJsonString);
    } catch (_) {
      // The engine's message may quote the payload
      return fail("INVALID_INPUT");
    }
  }

  function transform(route, rawJsonString, budgetMs) {
    try {
      const handler = ROUTES.get(route);
      if (handler === undefined) {
        fail("UNKNOWN_ROUTE");
      }
      const deadline = makeDeadline(route, budgetMs);
      const raw = parseInput(rawJsonString);
      checkDeadline(deadline);
      const output = handler(raw, deadline);
      checkDeadline(deadline);
      return JSON.stringify(output);
    } catch (error) {
      if (error instanceof Error && error.message.startsWith(ERROR_PREFIX)) {
        throw error;
      }
      // Engine errors may quote payload data, so only a fixed code may leave the adapter
      return fail("INVALID_SCHEMA");
    }
  }

  globalThis.SplatNet3Adapter = Object.freeze({
    schemaVersion: SCHEMA_VERSION,
    adapterVersion: ADAPTER_VERSION,
    metadata() {
      return JSON.stringify({ queryHashes: QUERY_HASHES });
    },
    transform,
  });
})();
