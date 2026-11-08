// SPDX-License-Identifier: MIT
#include "VZip.h"
#include <windows.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <string>
#include <system_error>
#include <vector>

namespace {
class FileReader final : public vzip::Reader {
    std::ifstream file_;
    uint64_t size_;
public:
    explicit FileReader(const std::filesystem::path& path) : file_(path, std::ios::binary) {
        if (!file_) throw vzip::Error(vzip::ErrorCode::Io, "Cannot open input file");
        file_.seekg(0, std::ios::end);
        const auto size = file_.tellg();
        if (size < 0) throw vzip::Error(vzip::ErrorCode::Io, "Cannot determine input size");
        size_ = uint64_t(size);
    }
    uint64_t Size() const override { return size_; }
    void Read(uint64_t offset, uint8_t* data, size_t count) override {
        if (offset > size_ || count > size_ - offset)
            throw vzip::Error(vzip::ErrorCode::Io, "Input offset out of range");
        file_.clear();
        file_.seekg(std::streamoff(offset));
        file_.read(reinterpret_cast<char*>(data), std::streamsize(count));
        if (!file_) throw vzip::Error(vzip::ErrorCode::Io, "Input read failed");
    }
};
class NullSink final : public vzip::Sink {
    void Write(const uint8_t*, size_t) override {}
};
class AtomicFile final : public vzip::Sink {
    HANDLE file_ = INVALID_HANDLE_VALUE;
    std::filesystem::path temporary_;
    std::filesystem::path destination_;
public:
    explicit AtomicFile(const std::filesystem::path& destination) : destination_(std::filesystem::absolute(destination)) {
        if (GetFileAttributesW(destination_.c_str()) != INVALID_FILE_ATTRIBUTES)
            throw vzip::Error(vzip::ErrorCode::Io, "Output already exists; refusing overwrite");
        for (unsigned attempt = 0; attempt < 32; ++attempt) {
            temporary_ = destination_;
            temporary_ += L".vzip-tmp-" + std::to_wstring(GetCurrentProcessId()) + L"-" +
                std::to_wstring(GetTickCount64()) + L"-" + std::to_wstring(attempt);
            file_ = CreateFileW(temporary_.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                FILE_ATTRIBUTE_TEMPORARY, nullptr);
            if (file_ != INVALID_HANDLE_VALUE) return;
            if (GetLastError() != ERROR_FILE_EXISTS) break;
        }
        temporary_.clear();
        throw vzip::Error(vzip::ErrorCode::Io, "Cannot create temporary output");
    }
    ~AtomicFile() {
        if (file_ != INVALID_HANDLE_VALUE) CloseHandle(file_);
        if (!temporary_.empty()) DeleteFileW(temporary_.c_str());
    }
    void Write(const uint8_t* data, size_t count) override {
        DWORD written = 0;
        if (!WriteFile(file_, data, DWORD(count), &written, nullptr) || written != count)
            throw vzip::Error(vzip::ErrorCode::Io, "Output write failed");
    }
    void Commit() {
        if (!FlushFileBuffers(file_)) throw vzip::Error(vzip::ErrorCode::Io, "Output flush failed");
        if (!CloseHandle(file_)) { file_ = INVALID_HANDLE_VALUE; throw vzip::Error(vzip::ErrorCode::Io, "Output close failed"); }
        file_ = INVALID_HANDLE_VALUE;
        if (!MoveFileExW(temporary_.c_str(), destination_.c_str(), MOVEFILE_WRITE_THROUGH))
            throw vzip::Error(vzip::ErrorCode::Io, "Cannot commit output; an existing output is never replaced");
        temporary_.clear();
    }
};
}
int wmain(int argc, wchar_t** argv) {
    if (argc == 2 && std::wstring(argv[1]) == L"--help") {
        std::cout << "vzip-cli " VZIP_VERSION "\nUsage / 用法:\n"
                  << "  vzip inspect INPUT\n  vzip test INPUT [--base SOURCE]\n"
                  << "  vzip extract INPUT OUTPUT [--base SOURCE]\n"
                  << "VZa / VSZa / VSZd. VSZd needs --base; VZd is unsupported.\n"
                  << "支持 VZa / VSZa / VSZd；VSZd 需指定 --base，暂不支持 VZd。\n"
                  << "Existing output is never overwritten / 不覆盖已有输出。\n";
        return 0;
    }
    const std::wstring command = argc > 1 ? argv[1] : L"";
    std::vector<std::filesystem::path> paths;
    std::filesystem::path base_path;
    bool has_base = false, positional_only = false, valid = true;
    for (int index = 2; index < argc; ++index) {
        const std::wstring value(argv[index]);
        if (!positional_only && value == L"--") { positional_only = true; continue; }
        if (!positional_only && value == L"--base") {
            if (has_base || index + 1 == argc || !argv[index + 1][0]) { valid = false; break; }
            has_base = true;
            base_path = argv[++index];
        } else if (!positional_only && value.rfind(L"--", 0) == 0) {
            valid = false; break;
        } else {
            paths.emplace_back(value);
        }
    }
    if (!valid || !(((command == L"inspect" || command == L"test") && paths.size() == 1) ||
                   (command == L"extract" && paths.size() == 2)) ||
        (command == L"inspect" && has_base)) {
        std::cerr << "Invalid arguments / 参数错误。Use vzip --help.\n";
        return 2;
    }
    try {
        FileReader reader(paths[0]);
        const auto frame = vzip::Inspect(reader);
        if (command == L"inspect") {
            std::cout << "format=" << vzip::FormatName(frame.format)
                      << "\npacked_size=" << frame.packed_size
                      << "\nunpacked_size=" << frame.unpacked_size
                      << "\ncrc32=" << std::hex << frame.crc << std::dec
                      << "\nrequires_base=" << (frame.format == vzip::Format::VSZd ? "true" : "false")
                      << "\nintegrity_checked=false\n";
            return 0;
        }
        if (has_base && frame.format != vzip::Format::VSZd) {
            std::cerr << "--base is only valid for VSZd / --base 仅用于 VSZd。\n";
            return 2;
        }
        if (frame.format == vzip::Format::VSZd && !has_base)
            throw vzip::Error(vzip::ErrorCode::MissingBase, "VSZd requires --base PATH / VSZd 需要 --base 指定配对旧块");
        std::unique_ptr<FileReader> base;
        if (has_base) base = std::make_unique<FileReader>(base_path);
        if (command == L"test") {
            NullSink sink;
            vzip::Decode(reader, frame, sink, {}, {}, base.get());
        } else {
            AtomicFile output(paths[1]);
            vzip::Decode(reader, frame, output, {}, {}, base.get());
            output.Commit();
        }
        std::cout << "OK / 成功: " << vzip::FormatName(frame.format) << ", " << frame.unpacked_size << " bytes\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "Error / 错误: " << error.what() << '\n';
        return 1;
    }
}
