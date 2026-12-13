// Build one textual DXIL module with Microsoft's DirectX Shader Compiler.
// Run as a short-lived process. The caller verifies the resulting bytes.
#ifdef _WIN32
#include <windows.h>
#include <dxcapi.h>
#else
#include <dxc/dxcapi.h>
#endif
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>
#include <cstdint>

static void check(HRESULT hr, const char* what) {
    if (FAILED(hr)) {
        std::cerr << what << " failed, HRESULT 0x" << std::hex << (uint32_t)hr << "\n";
        std::exit(1);
    }
}
static IDxcBlob* result(IDxcOperationResult* op, const char* what) {
    HRESULT status;
    check(op->GetStatus(&status), "GetStatus");
    IDxcBlobEncoding* errors = nullptr;
    if (SUCCEEDED(op->GetErrorBuffer(&errors)) && errors) {
        std::cerr.write(static_cast<const char*>(errors->GetBufferPointer()), errors->GetBufferSize());
        errors->Release();
    }
    check(status, what);
    IDxcBlob* output = nullptr;
    check(op->GetResult(&output), "GetResult");
    op->Release();
    if (!output) { std::cerr << "Missing output blob\n"; std::exit(1); }
    return output;
}
int main(int argc, char** argv) {
    if (argc != 3) { std::cerr << "Usage: assemble input.ll output.dxil\n"; return 2; }
    if (std::filesystem::exists(argv[2])) {
        std::cerr << "Choose a new output file.\n";
        return 2;
    }
    std::ifstream in(argv[1], std::ios::binary);
    std::string text((std::istreambuf_iterator<char>(in)), {});
    if (text.empty() || text.size() > UINT32_MAX || in.bad()) return 2;
    IDxcUtils* utils = nullptr;
    IDxcAssembler* assembler = nullptr;
    IDxcValidator* validator = nullptr;
    check(DxcCreateInstance(CLSID_DxcUtils, IID_PPV_ARGS(&utils)), "IDxcUtils");
    check(DxcCreateInstance(CLSID_DxcAssembler, IID_PPV_ARGS(&assembler)), "IDxcAssembler");
    check(DxcCreateInstance(CLSID_DxcValidator, IID_PPV_ARGS(&validator)), "IDxcValidator");
    IDxcBlobEncoding* source = nullptr;
    check(utils->CreateBlobFromPinned(text.c_str(), (UINT32)text.size(), DXC_CP_UTF8, &source), "CreateBlobFromPinned");
    IDxcOperationResult* op = nullptr;
    check(assembler->AssembleToContainer(source, &op), "AssembleToContainer");
    IDxcBlob* container = result(op, "assembly");
    op = nullptr;
    check(validator->Validate(container, DxcValidatorFlags_Default, &op), "Validate");
    IDxcBlob* validated = result(op, "validation");
    std::ofstream out(argv[2], std::ios::binary);
    out.write(static_cast<const char*>(validated->GetBufferPointer()), validated->GetBufferSize());
    out.close();
    validated->Release();
    container->Release();
    source->Release();
    validator->Release();
    assembler->Release();
    utils->Release();
    return out.fail() ? 1 : 0;
}
