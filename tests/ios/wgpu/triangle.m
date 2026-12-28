// The check of the pinned static wgpu-native in the iOS simulator (tests/ios/wgpu/run.sh). The app draws a red
// triangle on blue, once into a texture and once into a CAMetalLayer surface, and reads the pixels of both back.
// Each check prints one line. The app exits with 0 only if every check passed.
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>
#include <webgpu/wgpu.h>

enum { SIZE = 256, ROW_BYTES = SIZE * 4 }; // WebGPU copies rows in multiples of 256 bytes.
#define TEXT(s) ((WGPUStringView){.data = (s), .length = sizeof(s) - 1})

// The corners in pixels are (128, 32), (32, 224) and (224, 224).
static const char SHADER[] =
    "@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {\n"
    "  var p = array(vec2f(0, 0.75), vec2f(-0.75, -0.75), vec2f(0.75, -0.75));\n"
    "  return vec4f(p[i], 0, 1);\n"
    "}\n"
    "@fragment fn fs() -> @location(0) vec4f { return vec4f(1, 0, 0, 1); }\n";

static WGPUInstance instance;
static WGPUDevice device;
static WGPUQueue queue;

static void fail(const char *what, WGPUStringView message) {
	printf("wgpu-ios: FAIL %s: %.*s\n", what, message.data ? (int)message.length : 0, message.data ? message.data : "");
	exit(1);
}

static void on_adapter(WGPURequestAdapterStatus status, WGPUAdapter adapter, WGPUStringView message, void *out, void *unused) {
	if (status != WGPURequestAdapterStatus_Success) fail("adapter", message);
	*(WGPUAdapter *)out = adapter;
}

static void on_device(WGPURequestDeviceStatus status, WGPUDevice made, WGPUStringView message, void *out, void *unused) {
	if (status != WGPURequestDeviceStatus_Success) fail("device", message);
	*(WGPUDevice *)out = made;
}

static void on_error(WGPUDevice const *from, WGPUErrorType type, WGPUStringView message, void *a, void *b) {
	fail("device error", message);
}

static void on_map(WGPUMapAsyncStatus status, WGPUStringView message, void *out, void *unused) {
	if (status != WGPUMapAsyncStatus_Success) fail("map", message);
	*(bool *)out = true;
}

static WGPURenderPipeline make_pipeline(WGPUTextureFormat format) {
	WGPUShaderSourceWGSL source = {.chain = {.sType = WGPUSType_ShaderSourceWGSL}, .code = TEXT(SHADER)};
	WGPUShaderModule module = wgpuDeviceCreateShaderModule(device, &(WGPUShaderModuleDescriptor){.nextInChain = &source.chain});
	WGPUColorTargetState target = {.format = format, .writeMask = WGPUColorWriteMask_All};
	WGPUFragmentState fragment = {.module = module, .entryPoint = TEXT("fs"), .targetCount = 1, .targets = &target};
	WGPURenderPipeline pipeline = wgpuDeviceCreateRenderPipeline(device, &(WGPURenderPipelineDescriptor){
		.vertex = {.module = module, .entryPoint = TEXT("vs")},
		.primitive = {.topology = WGPUPrimitiveTopology_TriangleList},
		.multisample = {.count = 1, .mask = 0xFFFFFFFF},
		.fragment = &fragment,
	});
	wgpuShaderModuleRelease(module);
	return pipeline;
}

// Draws into `texture` (SIZE x SIZE, BGRA) and checks one pixel in the triangle and the four corners outside it.
static bool draw_and_check(const char *name, WGPUTexture texture, WGPUTextureFormat format) {
	WGPURenderPipeline pipeline = make_pipeline(format);
	WGPUBuffer pixels = wgpuDeviceCreateBuffer(device, &(WGPUBufferDescriptor){
		.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead, .size = ROW_BYTES * SIZE});
	WGPUTextureView view = wgpuTextureCreateView(texture, NULL);
	WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
	WGPURenderPassColorAttachment color = {.view = view, .depthSlice = WGPU_DEPTH_SLICE_UNDEFINED,
		.loadOp = WGPULoadOp_Clear, .storeOp = WGPUStoreOp_Store, .clearValue = {0, 0, 1, 1}};
	WGPURenderPassEncoder pass = wgpuCommandEncoderBeginRenderPass(encoder, &(WGPURenderPassDescriptor){
		.colorAttachmentCount = 1, .colorAttachments = &color});
	wgpuRenderPassEncoderSetPipeline(pass, pipeline);
	wgpuRenderPassEncoderDraw(pass, 3, 1, 0, 0);
	wgpuRenderPassEncoderEnd(pass);
	wgpuCommandEncoderCopyTextureToBuffer(encoder, &(WGPUTexelCopyTextureInfo){.texture = texture, .aspect = WGPUTextureAspect_All},
		&(WGPUTexelCopyBufferInfo){.buffer = pixels, .layout = {.bytesPerRow = ROW_BYTES, .rowsPerImage = SIZE}},
		&(WGPUExtent3D){SIZE, SIZE, 1});
	WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
	wgpuQueueSubmit(queue, 1, &commands);

	bool mapped = false;
	wgpuBufferMapAsync(pixels, WGPUMapMode_Read, 0, ROW_BYTES * SIZE,
		(WGPUBufferMapCallbackInfo){.mode = WGPUCallbackMode_AllowSpontaneous, .callback = on_map, .userdata1 = &mapped});
	wgpuDevicePoll(device, true, NULL, 0);
	if (!mapped) fail(name, TEXT("the buffer was not mapped"));

	const uint8_t *bgra = wgpuBufferGetConstMappedRange(pixels, 0, ROW_BYTES * SIZE);
	const uint32_t RED = 0xFFFF0000, BLUE = 0xFF0000FF; // BGRA bytes as a little-endian word: 0xAARRGGBB.
	const struct { int x, y; uint32_t want; } points[] = {
		{128, 150, RED}, {8, 8, BLUE}, {248, 8, BLUE}, {8, 248, BLUE}, {248, 248, BLUE}};
	bool ok = true;
	for (size_t i = 0; i < sizeof points / sizeof *points; i++) {
		uint32_t got;
		memcpy(&got, bgra + points[i].y * ROW_BYTES + points[i].x * 4, 4);
		if (got != points[i].want) {
			printf("wgpu-ios: %s pixel %d,%d is %08x, not %08x\n", name, points[i].x, points[i].y, got, points[i].want);
			ok = false;
		}
	}
	int red = 0;
	for (int i = 0; i < SIZE * SIZE; i++) red += ((const uint32_t *)bgra)[i] == RED;
	printf("wgpu-ios: %s %s, %d red pixels (the area is 18432)\n", ok ? "ok" : "FAIL", name, red);
	ok = ok && red > 18000 && red < 18900;

	wgpuBufferRelease(pixels);
	wgpuCommandBufferRelease(commands);
	wgpuRenderPassEncoderRelease(pass);
	wgpuCommandEncoderRelease(encoder);
	wgpuTextureViewRelease(view);
	wgpuRenderPipelineRelease(pipeline);
	return ok;
}

static bool check_texture(void) {
	const WGPUTextureFormat format = WGPUTextureFormat_BGRA8Unorm;
	WGPUTexture texture = wgpuDeviceCreateTexture(device, &(WGPUTextureDescriptor){
		.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_CopySrc, .dimension = WGPUTextureDimension_2D,
		.size = {SIZE, SIZE, 1}, .format = format, .mipLevelCount = 1, .sampleCount = 1});
	bool ok = draw_and_check("texture", texture, format);
	wgpuTextureRelease(texture);
	return ok;
}

static bool check_surface(WGPUSurface surface) {
	const WGPUTextureFormat format = WGPUTextureFormat_BGRA8Unorm;
	wgpuSurfaceConfigure(surface, &(WGPUSurfaceConfiguration){.device = device, .format = format,
		.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_CopySrc, .width = SIZE, .height = SIZE,
		.alphaMode = WGPUCompositeAlphaMode_Auto, .presentMode = WGPUPresentMode_Fifo});
	WGPUSurfaceTexture frame = {0};
	wgpuSurfaceGetCurrentTexture(surface, &frame);
	if (frame.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal) {
		printf("wgpu-ios: FAIL surface: texture status %x\n", frame.status);
		return false;
	}
	bool ok = draw_and_check("surface", frame.texture, format);
	if (wgpuSurfacePresent(surface) != WGPUStatus_Success) {
		printf("wgpu-ios: FAIL surface: present\n");
		ok = false;
	}
	wgpuTextureRelease(frame.texture);
	return ok;
}

static void run_checks(CAMetalLayer *layer) {
	instance = wgpuCreateInstance(NULL);
	WGPUSurfaceSourceMetalLayer source = {.chain = {.sType = WGPUSType_SurfaceSourceMetalLayer}, .layer = (__bridge void *)layer};
	WGPUSurface surface = wgpuInstanceCreateSurface(instance, &(WGPUSurfaceDescriptor){.nextInChain = &source.chain});

	// wgpu-native calls both request callbacks before the request function returns.
	WGPUAdapter adapter = NULL;
	wgpuInstanceRequestAdapter(instance, &(WGPURequestAdapterOptions){.compatibleSurface = surface},
		(WGPURequestAdapterCallbackInfo){.mode = WGPUCallbackMode_AllowSpontaneous, .callback = on_adapter, .userdata1 = &adapter});
	if (!adapter) fail("adapter", TEXT("no callback"));
	WGPUAdapterInfo info = {0};
	wgpuAdapterGetInfo(adapter, &info);
	printf("wgpu-ios: version %08x, adapter %.*s, backend %d\n", wgpuGetVersion(), (int)info.device.length, info.device.data, info.backendType);

	wgpuAdapterRequestDevice(adapter, &(WGPUDeviceDescriptor){.uncapturedErrorCallbackInfo = {.callback = on_error}},
		(WGPURequestDeviceCallbackInfo){.mode = WGPUCallbackMode_AllowSpontaneous, .callback = on_device, .userdata1 = &device});
	if (!device) fail("device", TEXT("no callback"));
	queue = wgpuDeviceGetQueue(device);

	bool texture_ok = check_texture();
	bool surface_ok = check_surface(surface);
	bool ok = texture_ok && surface_ok;
	printf("wgpu-ios: %s\n", ok ? "PASS" : "FAIL");
	exit(ok ? 0 : 1);
}

@interface App : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation App
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	self.window.rootViewController = [UIViewController new];
	[self.window makeKeyAndVisible];
	CAMetalLayer *layer = [CAMetalLayer layer];
	layer.frame = CGRectMake(40, 120, SIZE, SIZE);
	[self.window.rootViewController.view.layer addSublayer:layer];
	// The layer gives a drawable only after the window is on the screen.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ run_checks(layer); });
	return YES;
}
@end

int main(int argc, char **argv) {
	setvbuf(stdout, NULL, _IOLBF, 0);
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, NSStringFromClass(App.class));
	}
}
