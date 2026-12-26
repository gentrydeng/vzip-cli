// SPDX-License-Identifier: MIT
#include "Common/MyInitGuid.h"
#include "7zip/Archive/IArchive.h"
#include "TestSupport.h"
#include <algorithm>
#include <iostream>
#include <string>

namespace {
struct Input final : IInStream {
    ULONG refs = 1;
    std::vector<uint8_t> bytes = FixtureVZa();
    uint64_t position = 0;
    bool fail = false;
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) noexcept override {
        *object = nullptr;
        if (iid != IID_IUnknown && iid != IID_ISequentialInStream && iid != IID_IInStream) return E_NOINTERFACE;
        *object = static_cast<IInStream*>(this); AddRef(); return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() noexcept override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() noexcept override { return --refs; }
    HRESULT STDMETHODCALLTYPE Read(void* data, UInt32 size, UInt32* done) noexcept override {
        *done = 0;
        if (fail) return E_ACCESSDENIED;
        const size_t count = std::min<size_t>({size, 7, bytes.size() - size_t(position)});
        std::memcpy(data, bytes.data() + size_t(position), count);
        position += count; *done = UInt32(count); return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Seek(Int64 offset, UInt32 origin, UInt64* result) noexcept override {
        Int64 base = origin == STREAM_SEEK_SET ? 0 : origin == STREAM_SEEK_CUR ? Int64(position) : Int64(bytes.size());
        if (offset < -base || uint64_t(base + offset) > bytes.size()) return E_INVALIDARG;
        position = uint64_t(base + offset);
        if (result) *result = position;
        return S_OK;
    }
};
struct Output final : ISequentialOutStream {
    ULONG refs = 1;
    std::vector<uint8_t> bytes;
    bool fail_after_first_write = false;
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) noexcept override {
        *object = nullptr;
        if (iid != IID_IUnknown && iid != IID_ISequentialOutStream) return E_NOINTERFACE;
        *object = static_cast<ISequentialOutStream*>(this); AddRef(); return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() noexcept override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() noexcept override { return --refs; }
    HRESULT STDMETHODCALLTYPE Write(const void* data, UInt32 count, UInt32* done) noexcept override {
        if (fail_after_first_write && !bytes.empty()) { *done = 0; return STG_E_MEDIUMFULL; }
        *done = std::min<UInt32>(count, 3);
        const auto first = static_cast<const uint8_t*>(data);
        bytes.insert(bytes.end(), first, first + *done);
        return S_OK;
    }
};
struct Callback final : IArchiveExtractCallback {
    Output output;
    Int32 result = -1;
    bool abort = false;
    bool skip = false;
    ULONG refs = 1;
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) noexcept override {
        *object = nullptr;
        if (iid != IID_IUnknown && iid != IID_IProgress && iid != IID_IArchiveExtractCallback) return E_NOINTERFACE;
        *object = static_cast<IArchiveExtractCallback*>(this); AddRef(); return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() noexcept override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() noexcept override { return --refs; }
    HRESULT STDMETHODCALLTYPE SetTotal(UInt64) noexcept override { return S_OK; }
    HRESULT STDMETHODCALLTYPE SetCompleted(const UInt64*) noexcept override { return abort ? E_ABORT : S_OK; }
    HRESULT STDMETHODCALLTYPE GetStream(UInt32, ISequentialOutStream** stream, Int32 mode) noexcept override {
        *stream = nullptr;
        if (!skip && mode == NArchive::NExtract::NAskMode::kExtract) { *stream = &output; output.AddRef(); }
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE PrepareOperation(Int32) noexcept override { return S_OK; }
    HRESULT STDMETHODCALLTYPE SetOperationResult(Int32 value) noexcept override { result = value; return S_OK; }
};
struct OpenCallback final : IArchiveOpenCallback, IArchiveOpenVolumeCallback {
    ULONG refs = 1;
    Input base;
    std::wstring filename = L"测试 & !.vszd";
    std::wstring requested;
    unsigned requests = 0;
    bool missing = false, abort = false;
    HRESULT stream_status = S_OK;
    OpenCallback() { base.bytes = FixtureBase(); }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) noexcept override {
        if (!object) return E_POINTER;
        *object = nullptr;
        if (iid == IID_IUnknown || iid == IID_IArchiveOpenCallback)
            *object = static_cast<IArchiveOpenCallback*>(this);
        else if (iid == IID_IArchiveOpenVolumeCallback)
            *object = static_cast<IArchiveOpenVolumeCallback*>(this);
        else return E_NOINTERFACE;
        AddRef(); return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() noexcept override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() noexcept override { return --refs; }
    HRESULT STDMETHODCALLTYPE SetTotal(const UInt64*, const UInt64*) noexcept override { return S_OK; }
    HRESULT STDMETHODCALLTYPE SetCompleted(const UInt64*, const UInt64*) noexcept override { return abort ? E_ABORT : S_OK; }
    HRESULT STDMETHODCALLTYPE GetProperty(PROPID id, PROPVARIANT* value) noexcept override {
        PropVariantInit(value);
        if (id == kpidName) {
            value->bstrVal = SysAllocStringLen(filename.data(), UINT(filename.size()));
            if (!value->bstrVal) return E_OUTOFMEMORY;
            value->vt = VT_BSTR;
        }
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetStream(const wchar_t* name, IInStream** stream) noexcept override {
        *stream = nullptr;
        requested = name; ++requests;
        if (stream_status != S_OK) return stream_status;
        if (missing) return S_FALSE;
        *stream = &base; base.AddRef(); return S_OK;
    }
};
}
int wmain(int argc, wchar_t** argv) {
    if (argc != 2) return 2;
    HMODULE module = LoadLibraryExW(argv[1], nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (!module) { std::cerr << "LoadLibrary error=" << GetLastError() << '\n'; return 1; }
    IInArchive* archive = nullptr;
    unsigned passed = 0;
    try {
        using Count = HRESULT (WINAPI*)(UInt32*);
        using Property = HRESULT (WINAPI*)(UInt32, PROPID, PROPVARIANT*);
        using Create = HRESULT (WINAPI*)(const GUID*, const GUID*, void**);
        const auto count = reinterpret_cast<Count>(GetProcAddress(module, "GetNumberOfFormats"));
        const auto property = reinterpret_cast<Property>(GetProcAddress(module, "GetHandlerProperty2"));
        const auto create = reinterpret_cast<Create>(GetProcAddress(module, "CreateObject"));
        Require(count && property && create, "missing exports"); ++passed;
        UInt32 formats = 0;
        Require(count(&formats) == S_OK && formats == 3, "format count"); ++passed;
        GUID zstd_class_id{}, delta_class_id{};
        for (UInt32 index = 0; index < formats; ++index) {
            PROPVARIANT value{};
            Require(property(index, NArchive::NHandlerPropID::kClassID, &value) == S_OK &&
                value.vt == VT_BSTR && SysStringByteLen(value.bstrVal) == sizeof(GUID), "class property");
            GUID class_id; std::memcpy(&class_id, value.bstrVal, sizeof(class_id)); PropVariantClear(&value);
            void* object = nullptr;
            Require(create(&class_id, &IID_IInArchive, &object) == S_OK, "create object");
            auto* probe = static_cast<IInArchive*>(object);
            Input unrelated;
            unrelated.bytes.assign(64, 0);
            Require(probe->Open(&unrelated, nullptr, nullptr) == S_FALSE, "unrelated format rejected");
            // Mirrors CArc::ReadBasicProps after a failed format probe.
            for (const PROPID id : {kpidErrorFlags, kpidWarningFlags, kpidError, kpidWarning, kpidPhySize}) {
                PROPVARIANT empty{};
                Require(probe->GetArchiveProperty(id, &empty) == S_OK && empty.vt == VT_EMPTY,
                    "rejected probe leaves empty diagnostic properties");
                PropVariantClear(&empty);
            }
            Require(unrelated.refs == 1, "rejected probe releases input"); ++passed;
            probe->Release();
            Require(property(index, NArchive::NHandlerPropID::kUpdate, &value) == S_OK && value.boolVal == VARIANT_FALSE,
                "read-only declaration"); PropVariantClear(&value); ++passed;
            if (index == 0) { Require(create(&class_id, &IID_IInArchive, reinterpret_cast<void**>(&archive)) == S_OK, "create VZa"); }
            if (index == 1) zstd_class_id = class_id;
            if (index == 2) delta_class_id = class_id;
        }
        Input input;
        Require(archive->Open(&input, nullptr, nullptr) == S_OK, "Open"); ++passed;
        UInt32 items = 0; archive->GetNumberOfItems(&items); Require(items == 1, "item count"); ++passed;
        Callback extraction;
        Require(archive->Extract(nullptr, UINT32_MAX, 0, &extraction) == S_OK && extraction.result == 0, "extraction");
        Require(std::string(extraction.output.bytes.begin(), extraction.output.bytes.end()) == "Valve VZip test\n", "partial IO bytes"); ++passed;
        Require(extraction.output.refs == 1, "output stream released"); ++passed;
        Callback testing;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &testing) == S_OK && testing.result == 0 && testing.output.bytes.empty(), "test mode"); ++passed;
        Callback cancellation; cancellation.abort = true;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &cancellation) == E_ABORT, "cancellation"); ++passed;
        Callback skipped; skipped.skip = true;
        Require(archive->Extract(nullptr, UINT32_MAX, 0, &skipped) == S_OK && skipped.result == -1, "skip"); ++passed;
        UInt32 invalid = 1;
        Require(archive->Extract(&invalid, 1, 0, &testing) == E_INVALIDARG, "invalid selection"); ++passed;
        input.bytes[input.bytes.size() - 10] ^= 1;
        Callback corrupt;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &corrupt) == S_OK &&
            corrupt.result == NArchive::NExtract::NOperationResult::kCRCError, "CRC result"); ++passed;
        input.fail = true;
        Callback fault;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &fault) == E_ACCESSDENIED, "input IO error propagation"); ++passed;
        archive->Close(); Require(input.refs == 1, "input stream released"); ++passed;
        archive->Release(); archive = nullptr;
        Require(create(&zstd_class_id, &IID_IInArchive, reinterpret_cast<void**>(&archive)) == S_OK, "create VSZa");
        Input full; full.bytes = FixtureVSZa();
        Require(archive->Open(&full, nullptr, nullptr) == S_OK, "VSZa opens without a source"); ++passed;
        Callback disk_full; disk_full.output.fail_after_first_write = true;
        Require(archive->Extract(nullptr, UINT32_MAX, 0, &disk_full) == STG_E_MEDIUMFULL &&
            disk_full.output.bytes.size() == 3 && disk_full.output.refs == 1 && disk_full.result == -1,
            "partial output failure propagates and releases the stream"); ++passed;
        Callback retry;
        Require(archive->Extract(nullptr, UINT32_MAX, 0, &retry) == S_OK && retry.result == 0 &&
            retry.output.bytes == FixtureVSZaPlain() && retry.output.refs == 1,
            "VSZa extraction after a failed write"); ++passed;
        archive->Close(); Require(full.refs == 1, "VSZa input stream released"); ++passed;
        archive->Release(); archive = nullptr;
        Require(create(&delta_class_id, &IID_IInArchive, reinterpret_cast<void**>(&archive)) == S_OK, "create VSZd"); ++passed;
        Input delta; delta.bytes = FixtureVSZd();
        Require(archive->Open(&delta, nullptr, nullptr) == S_OK, "delta opens without source"); ++passed;
        archive->GetNumberOfItems(&items); Require(items == 1, "delta listing without source"); ++passed;
        Callback missing_callback;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &missing_callback) == S_OK &&
            missing_callback.result == NArchive::NExtract::NOperationResult::kUnavailable, "delta unavailable without volume callback"); ++passed;
        OpenCallback volume;
        volume.filename = L"C:\\ignored\\测试 & !.vszd";
        Require(archive->Open(&delta, nullptr, &volume) == S_OK && volume.requests == 0, "delta Open does not fetch source"); ++passed;
        Callback delta_test;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &delta_test) == S_OK && delta_test.result == 0,
            "delta test with volume source"); ++passed;
        Require(volume.requested == L"测试 & !.vszd.base" && volume.base.refs == 1,
            "source request is complete leaf filename and source released"); ++passed;
        Callback delta_extract;
        Require(archive->Extract(nullptr, UINT32_MAX, 0, &delta_extract) == S_OK && delta_extract.result == 0 &&
            delta_extract.output.bytes == FixtureDeltaPlain() && delta_extract.output.refs == 1,
            "delta partial IO extraction"); ++passed;
        volume.missing = true;
        Callback missing_source;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &missing_source) == S_OK &&
            missing_source.result == NArchive::NExtract::NOperationResult::kUnavailable, "missing companion result"); ++passed;
        volume.missing = false;
        volume.base.bytes.assign(1024, 0);
        Callback wrong_source;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &wrong_source) == S_OK &&
            wrong_source.result != NArchive::NExtract::NOperationResult::kOK, "wrong companion rejected"); ++passed;
        volume.base.bytes = FixtureBase();
        volume.stream_status = E_ABORT;
        Callback source_cancel;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &source_cancel) == E_ABORT, "source callback cancellation propagates"); ++passed;
        volume.stream_status = S_OK; volume.base.fail = true;
        Callback source_fault;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &source_fault) == E_ACCESSDENIED,
            "source read error propagates"); ++passed;
        volume.base.fail = false;
        const unsigned before_requests = volume.requests;
        volume.filename.assign(L"bad\0name.vszd", 13);
        Require(archive->Open(&delta, nullptr, &volume) == S_OK, "embedded NUL metadata still lists");
        Callback invalid_name;
        Require(archive->Extract(nullptr, UINT32_MAX, 1, &invalid_name) == S_OK &&
            invalid_name.result == NArchive::NExtract::NOperationResult::kUnavailable &&
            volume.requests == before_requests, "embedded NUL cannot redirect source"); ++passed;
        archive->Close();
        Require(volume.refs == 1 && volume.base.refs == 1 && delta.refs == 1, "delta COM lifetime"); ++passed;
        volume.abort = true;
        Require(archive->Open(&delta, nullptr, &volume) == E_ABORT && volume.refs == 1 && delta.refs == 1,
            "Open cancellation releases volume callback"); ++passed;
        archive->Release(); archive = nullptr;
        std::cout << "plugin passed=" << passed << " failed=0\n";
        FreeLibrary(module); return 0;
    } catch (const std::exception& error) {
        if (archive) archive->Release();
        std::cerr << "plugin passed=" << passed << " failed=1: " << error.what() << '\n';
        FreeLibrary(module); return 1;
    }
}
