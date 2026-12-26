// SPDX-License-Identifier: MIT
#pragma once
#include "VZip.h"
#include <cstring>
#include <vector>
#include <stdexcept>
struct MemoryReader : vzip::Reader {
    std::vector<uint8_t> bytes;
    explicit MemoryReader(std::vector<uint8_t> value) : bytes(std::move(value)) {}
    uint64_t Size() const override { return bytes.size(); }
    void Read(uint64_t offset, uint8_t* data, size_t count) override {
        if (offset > bytes.size() || count > bytes.size() - offset) throw std::runtime_error("read bounds");
        std::memcpy(data, bytes.data() + size_t(offset), count);
    }
};
struct MemorySink : vzip::Sink {
    std::vector<uint8_t> bytes;
    void Write(const uint8_t* data, size_t count) override { bytes.insert(bytes.end(), data, data + count); }
};
inline void Require(bool condition, const char* reason) {
    if (!condition) throw std::runtime_error(reason);
}
// Independent fixture: Python stdlib raw LZMA with lc=3/lp=0/pb=2,
// 8 MiB dictionary and EOS marker. Decompressed payload: "Valve VZip test\n".
inline std::vector<uint8_t> FixtureVZa() {
    return {0x56,0x5a,0x61,0,0,0,0,0x5d,0,0,0x80,0,0,0x2b,0x18,0x49,
        0x87,0x99,0x89,0xc5,0xfc,0x90,0xb8,0x6f,0x50,0xfc,0x8b,0x75,0xff,
        0xff,0x76,0x70,0xb5,0x3f,0xff,0xfc,0x32,0x70,0,0xfd,0xcc,0x6f,0x8c,
        0x10,0,0,0,0x7a,0x76};
}
// A synthetic stream from python-zstandard 0.25.0 (Zstd 1.5.7), level 3,
// write_checksum=True, write_content_size=False. Output crosses 64 KiB.
inline std::vector<uint8_t> FixtureVSZaPlain() {
    const char line[] = "Valve VZip test\n";
    std::vector<uint8_t> plain;
    plain.reserve(4097 * (sizeof(line) - 1));
    for (unsigned i = 0; i < 4097; ++i)
        plain.insert(plain.end(), line, line + sizeof(line) - 1);
    return plain;
}
inline std::vector<uint8_t> FixtureVSZa() {
    return {86,83,90,97,167,146,227,147,40,181,47,253,4,56,197,0,0,128,
        86,97,108,118,101,32,86,90,105,112,32,116,101,115,116,10,1,0,
        250,255,163,207,37,169,205,7,167,167,146,227,147,16,0,1,0,0,0,
        0,0,122,115,118};
}
// Independent synthetic delta: python-zstandard 0.25.0 (Zstd 1.5.7),
// raw-content dictionary, level 3. No Valve/game payload is included.
inline std::vector<uint8_t> FixtureBase() {
    std::vector<uint8_t> base(1024);
    uint32_t state = 0x12345678;
    for (auto& byte : base) {
        state ^= state << 13; state ^= state >> 17; state ^= state << 5;
        byte = uint8_t(state);
    }
    return base;
}
inline std::vector<uint8_t> FixtureDeltaPlain() {
    const auto base = FixtureBase();
    std::vector<uint8_t> plain(base.begin() + 128, base.begin() + 900);
    const char suffix[] = " delta test\n";
    plain.insert(plain.end(), suffix, suffix + sizeof(suffix) - 1);
    return plain;
}
inline std::vector<uint8_t> FixtureVSZd() {
    return {86,83,90,100,182,192,103,135,40,181,47,253,96,16,2,165,0,0,
        96,32,100,101,108,116,97,32,116,101,115,116,10,1,0,1,7,87,2,8,
        182,192,103,135,16,3,0,0,0,0,0,0,122,115,118};
}
