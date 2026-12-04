/* Says which Direct3D a Windows program gets: creates a Direct3D 11 and a
   Direct3D 12 device (no window) and prints the adapter, the highest shader
   model and the ray tracing and mesh shader tiers. Built by
   tests/compat_e2e_more.py with x86_64-w64-mingw32-gcc. */
#define COBJMACROS
#include <windows.h>
#include <stdio.h>
#include <d3d11.h>
#include <d3d12.h>
#include <dxgi1_4.h>

static const char *which(const char *dll) {
  static char path[MAX_PATH];
  HMODULE m = GetModuleHandleA(dll);
  if (!m) return "not loaded";
  GetModuleFileNameA(m, path, MAX_PATH);
  /* DXVK and VKD3D-Proton are native DLLs with these exports; Wine's own are builtin. */
  return path;
}

int main(void) {
  ID3D11Device *d11 = NULL; D3D_FEATURE_LEVEL got = 0;
  HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &d11, &got, NULL);
  printf("d3d11: hr=0x%08lx feature level=0x%x module=%s\n", hr, got, which("d3d11.dll"));
  if (d11) {
    IDXGIDevice *dx = NULL; IDXGIAdapter *ad = NULL; DXGI_ADAPTER_DESC desc;
    if (SUCCEEDED(ID3D11Device_QueryInterface(d11, &IID_IDXGIDevice, (void **)&dx)) && SUCCEEDED(IDXGIDevice_GetAdapter(dx, &ad))
        && SUCCEEDED(IDXGIAdapter_GetDesc(ad, &desc)))
      printf("adapter: %ls\n", desc.Description);
  }
  ID3D12Device *d12 = NULL;
  hr = D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_12_0, &IID_ID3D12Device, (void **)&d12);
  printf("d3d12: hr=0x%08lx module=%s\n", hr, which("d3d12.dll"));
  if (d12) {
    D3D12_FEATURE_DATA_SHADER_MODEL sm = { (D3D_SHADER_MODEL)0x68 };
    while (FAILED(ID3D12Device_CheckFeatureSupport(d12, D3D12_FEATURE_SHADER_MODEL, &sm, sizeof sm)) && sm.HighestShaderModel > D3D_SHADER_MODEL_5_1)
      sm.HighestShaderModel--;
    D3D12_FEATURE_DATA_D3D12_OPTIONS5 o5 = {0};
    ID3D12Device_CheckFeatureSupport(d12, D3D12_FEATURE_D3D12_OPTIONS5, &o5, sizeof o5);
    D3D12_FEATURE_DATA_D3D12_OPTIONS7 o7 = {0};
    ID3D12Device_CheckFeatureSupport(d12, D3D12_FEATURE_D3D12_OPTIONS7, &o7, sizeof o7);
    printf("d3d12: shader model %x.%x, raytracing tier %d, mesh shader tier %d\n",
           sm.HighestShaderModel >> 4, sm.HighestShaderModel & 15, o5.RaytracingTier, o7.MeshShaderTier);
  }
  return 0;
}
