/* bitmaptest.cpp — functional test for the d2d1 large-bitmap downscale patch.
 *
 * A D3D11 device is only required to support textures up to 16384 px per side
 * (D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION); VSTGUI filmstrip bitmaps larger than
 * that fail to create. The fork patch downscales the pixels to fit while
 * keeping the logical size.
 *
 * Pass criteria (exit 0):
 *   - normal bitmap (1024x64) creates, size == pixel size == 1024x64
 *   - oversized bitmap (20000x64) creates with S_OK
 *   - its GetPixelSize() reports the ORIGINAL 20000x64 (logical size kept)
 * The harness additionally greps the wine stderr for the patch's WARN
 * ("exceeds the maximum texture size, downscaling") to prove the downscale
 * path executed — the public getters report the logical size on both the
 * patched build and (with a permissive wined3d) the unpatched one, so the
 * WARN is what distinguishes patched from merely-tolerated.
 *
 * Build:  x86_64-w64-mingw32-g++ -std=gnu++17 -O1 -o bitmaptest.exe bitmaptest.cpp -ld2d1 -lwindowscodecs -luuid -lole32
 * Run:    wine bitmaptest.exe   (0 = oversized bitmap usable, 1 = not)
 */
#include <windows.h>
#include <d2d1.h>
#include <wincodec.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fail(const char *what, HRESULT hr)
{
    printf("FAIL: %s hr=0x%08x\n", what, (unsigned)hr);
    return 1;
}

int main(void)
{
    ID2D1Factory *factory = NULL;
    IWICImagingFactory *wic = NULL;
    IWICBitmap *wicbmp = NULL;
    ID2D1RenderTarget *rt = NULL;
    ID2D1Bitmap *bmp = NULL;
    HRESULT hr;
    int rc = 0;

    hr = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &factory);
    if (FAILED(hr)) return fail("D2D1CreateFactory", hr);

    hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) return fail("CoInitializeEx", hr);

    hr = CoCreateInstance(CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER,
            IID_IWICImagingFactory, (void **)&wic);
    if (FAILED(hr)) return fail("CoCreateInstance WIC", hr);

    /* Tiny WIC bitmap so the render target itself is small; we test the
     * standalone CreateBitmap path, not the target size. */
    hr = wic->CreateBitmap(64, 64, GUID_WICPixelFormat32bppBGRA,
            WICBitmapCacheOnLoad, &wicbmp);
    if (FAILED(hr)) return fail("WIC CreateBitmap", hr);

    D2D1_RENDER_TARGET_PROPERTIES rtp;
    rtp.pixelFormat.format = DXGI_FORMAT_B8G8R8A8_UNORM;
    rtp.pixelFormat.alphaMode = D2D1_ALPHA_MODE_PREMULTIPLIED;
    rtp.dpiX = 96.0f;
    rtp.dpiY = 96.0f;
    rtp.type = D2D1_RENDER_TARGET_TYPE_DEFAULT;
    rtp.usage = D2D1_RENDER_TARGET_USAGE_NONE;
    hr = factory->CreateWicBitmapRenderTarget(wicbmp, rtp, &rt);
    if (FAILED(hr)) return fail("CreateWicBitmapRenderTarget", hr);

    D2D1_BITMAP_PROPERTIES bp;
    memset(&bp, 0, sizeof(bp)); /* bitmapUsage stays 0 == D2D1_USAGE_DONT_CARE */
    bp.pixelFormat.format = DXGI_FORMAT_B8G8R8A8_UNORM;
    bp.pixelFormat.alphaMode = D2D1_ALPHA_MODE_PREMULTIPLIED;
    bp.dpiX = 96.0f;
    bp.dpiY = 96.0f;

    /* 1) control: a normal bitmap must keep working (no regression) */
    {
        const UINT w = 1024, h = 64, pitch = (w * 4 + 15) & ~15u;
        BYTE *data = (BYTE *)calloc(h, pitch);
        if (!data) return fail("calloc control", E_OUTOFMEMORY);
        D2D1_SIZE_U sz = { w, h };
        hr = rt->CreateBitmap(sz, data, pitch, &bp, &bmp);
        free(data);
        if (FAILED(hr)) return fail("CreateBitmap 1024x64 (control)", hr);
        D2D1_SIZE_F s = bmp->GetSize(); /* DIP size, FLOAT by spec */
        D2D1_SIZE_U p = bmp->GetPixelSize();
        printf("control 1024x64: size=%fx%f pixel=%ux%u\n", s.width, s.height, p.width, p.height);
        bmp->Release(); bmp = NULL;
        if (s.width != 1024.0f || s.height != 64.0f || p.width != 1024 || p.height != 64)
        {
            printf("FAIL: control bitmap sizes wrong\n");
            rc = 1;
        }
    }

    /* 2) oversized bitmap: the patched build downscales and keeps the logical size */
    {
        const UINT w = 20000, h = 64, pitch = (w * 4 + 15) & ~15u;
        BYTE *data = (BYTE *)calloc(h, pitch);
        if (!data) return fail("calloc oversized", E_OUTOFMEMORY);
        for (UINT i = 0; i < h * pitch; i += 4) data[i] = 0x80; /* cheap fill */
        D2D1_SIZE_U sz = { w, h };
        hr = rt->CreateBitmap(sz, data, pitch, &bp, &bmp);
        free(data);
        printf("oversized 20000x64: hr=0x%08x\n", (unsigned)hr);
        if (FAILED(hr))
        {
            printf("RESULT: OVERSIZED-UNUSABLE (CreateBitmap failed)\n");
            rc = 1;
        }
        else
        {
            D2D1_SIZE_U p = bmp->GetPixelSize();
            printf("oversized: pixel=%ux%u\n", p.width, p.height);
            if (p.width != w || p.height != h)
            {
                printf("FAIL: logical pixel size not preserved\n");
                rc = 1;
            }
            else printf("RESULT: OVERSIZED-USABLE, logical size kept\n");
            bmp->Release(); bmp = NULL;
        }
    }

    rt->Release();
    wicbmp->Release();
    wic->Release();
    factory->Release();
    CoUninitialize();
    return rc;
}
