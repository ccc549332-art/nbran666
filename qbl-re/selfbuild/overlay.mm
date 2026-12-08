// overlay.mm —— 游戏内绘制层（ImGui + Metal），功能对齐原版
//   Box / Bone / Line / HP / Name / Distance / TeamID / HeadDot /
//   ShowWeapon / ShowAgent / Alert360 / AIMarkDifferent / ESPScale /
//   Items(武器/弹药/护甲/医疗/投掷物/瞄具/死亡箱/空投) / Vehicles(血量/油量) / FPS
#import <UIKit/UIKit.h>
#include <stdio.h>
#include <math.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#include <QuartzCore/CADisplayLink.h>
#include "imgui.h"
#include "imgui_impl_metal.h"
#include "ue4.hpp"
#include "settings.h"
#include "snapshot.h"

extern void ESPGetSnapshot(TargetSnapshot* out);

@interface QBLOverlayWindow : UIWindow @end
@implementation QBLOverlayWindow
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent*)e { return NO; }
@end

@interface QBLOverlayVC : UIViewController <MTKViewDelegate>
@property (nonatomic, strong) MTKView* view_;
@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) id<MTLCommandQueue> queue;
@property (nonatomic, strong) CADisplayLink* link;
@property (nonatomic, assign) double lastTs;
@end

@implementation QBLOverlayVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.device = MTLCreateSystemDefaultDevice();
    self.view_ = [[MTKView alloc] initWithFrame:self.view.bounds device:self.device];
    self.view_.opaque = NO; self.view_.layer.opaque = NO;
    self.view_.backgroundColor = UIColor.clearColor;
    self.view_.framebufferOnly = NO;
    self.view_.delegate = self;
    self.view_.userInteractionEnabled = NO;
    [self.view addSubview:self.view_];
    self.queue = [self.device newCommandQueue];
    ImGui_ImplMetal_Init(self.device);
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)tick { [self.view_ draw]; }

// ---------------------------------------------------------------- 颜色
static ImU32 ColTeam(int team) {
    return team == 1 ? IM_COL32(255, 90, 90, 235) : IM_COL32(90, 200, 255, 235);
}

- (void)drawInMTKView:(MTKView*)view {
    TargetSnapshot snap;
    ESPGetSnapshot(&snap);

    MTLRenderPassDescriptor* rp = view.currentRenderPassDescriptor;
    if (!rp) return;
    id<MTLCommandBuffer> cmd = [self.queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:rp];
    ImGui_ImplMetal_NewFrame(rp);
    ImGui::NewFrame();
    ImDrawList* dl = ImGui::GetBackgroundDrawList();
    ImGuiIO& io = ImGui::GetIO();
    float W = io.DisplaySize.x, H = io.DisplaySize.y;
    float k = g_cfg.player.ESPScale;

    // ---------- 敌人 ----------
    for (int i = 0; i < snap.count; i++) {
        auto& e = snap.ents[i];
        ImU32 col = g_cfg.player.TeamID ? ColTeam(e.team) : IM_COL32(0, 255, 120, 235);
        if (!e.visible) col = IM_COL32(150, 150, 150, 150);   // 被掩体挡住：灰掉

        float h = (e.feet.y - e.head.y) * k;
        float w = h * 0.42f;
        float x0 = e.head.x - w / 2, x1 = e.head.x + w / 2;

        if (g_cfg.player.Box)
            dl->AddRect(ImVec2(x0, e.head.y), ImVec2(x1, e.feet.y), col, 0, 0, 1.6f);

        if (g_cfg.player.Bone && e.bones.ok[0] && e.bones.ok[1] && e.bones.ok[2]) {
            auto P = [&](int i2) { return ImVec2(e.bones.screen[i2].x, e.bones.screen[i2].y); };
            dl->AddLine(P(0), P(1), col, 1.2f);
            dl->AddLine(P(1), P(2), col, 1.2f);
        }

        if (g_cfg.player.Line) {
            dl->AddLine(ImVec2(W / 2, H), ImVec2(e.head.x, e.head.y), col, 1.0f);
        }

        if (g_cfg.player.HP) {
            float hpw = 3.0f * k;
            float hh  = h * (e.hp / 100.0f);
            dl->AddRectFilled(ImVec2(x0 - hpw - 3, e.feet.y - hh), ImVec2(x0 - 3, e.feet.y),
                              IM_COL32(0, 255, 0, 230));
        }

        if (g_cfg.player.Name && e.name[0]) {
            dl->AddText(ImVec2(e.head.x - 20, e.head.y - 16), col, e.name);
        }
        if (g_cfg.player.Distance) {
            char buf[32]; snprintf(buf, sizeof(buf), "%.0fm", e.dist);
            dl->AddText(ImVec2(e.head.x - 10, e.feet.y + 2), IM_COL32(255, 255, 255, 230), buf);
        }
        if (g_cfg.player.ShowWeapon && e.weapon[0]) {
            dl->AddText(ImVec2(x1 + 4, e.head.y + 4), IM_COL32(255, 220, 120, 230), e.weapon);
        }
        if (g_cfg.player.ShowAgent && e.agent[0]) {
            dl->AddText(ImVec2(x1 + 4, e.head.y + 18), IM_COL32(180, 220, 255, 230), e.agent);
        }
        if (g_cfg.player.HeadDot) {
            dl->AddCircleFilled(ImVec2(e.head.x, e.head.y), 3.0f * k,
                                g_cfg.player.AIMarkDifferent ? IM_COL32(255, 60, 60, 255)
                                                             : IM_COL32(255, 255, 255, 255), 12);
        }
    }

    // ---------- 360 警示：屏幕外的敌人画箭头 ----------
    if (g_cfg.player.Alert360) {
        for (int i = 0; i < snap.count; i++) {
            auto& e = snap.ents[i];
            if (e.head.x >= 0 && e.head.x <= W && e.head.y >= 0 && e.head.y <= H) continue;
            float cx = W / 2, cy = H / 2;
            float dx = e.head.x - cx, dy = e.head.y - cy;
            float len = sqrtf(dx * dx + dy * dy);
            if (len < 1.f) continue;
            float r = MIN(W, H) * 0.42f;
            ImVec2 p(cx + dx / len * r, cy + dy / len * r);
            dl->AddCircleFilled(p, 6.0f, IM_COL32(255, 60, 60, 220), 12);
        }
    }

    // ---------- 物品 / 载具 ----------
    for (int i = 0; i < snap.itemCount; i++) {
        auto& it = snap.items[i];
        ImU32 c = IM_COL32(255, 230, 120, 230);
        if (it.type == 7 /*DEADBOX*/)  c = IM_COL32(200, 140, 255, 230);
        if (it.type == 8 /*AIRDROP*/)  c = IM_COL32(255, 90, 220, 240);
        if (it.type == 9 /*VEHICLE*/)  c = IM_COL32(120, 255, 180, 230);

        dl->AddCircle(ImVec2(it.screen.x, it.screen.y), 4.0f, c, 10, 1.4f);
        char buf[64];
        snprintf(buf, sizeof(buf), "%s %.0fm", it.label, it.dist);
        dl->AddText(ImVec2(it.screen.x + 6, it.screen.y - 6), c, buf);

        if (it.type == 9 && g_cfg.vehicles.ShowHealth) {
            char b2[32]; snprintf(b2, sizeof(b2), "HP %.0f", it.hp);
            dl->AddText(ImVec2(it.screen.x + 6, it.screen.y + 8), c, b2);
        }
        if (it.type == 9 && g_cfg.vehicles.ShowFuel) {
            char b3[32]; snprintf(b3, sizeof(b3), "Fuel %.0f", it.fuel);
            dl->AddText(ImVec2(it.screen.x + 6, it.screen.y + 20), c, b3);
        }
    }

    // ---------- FPS / 水印 ----------
    if (g_cfg.setting.DrawFPS) {
        char f[32]; snprintf(f, sizeof(f), "FPS %.0f", snap.fps);
        dl->AddText(ImVec2(12, 12), IM_COL32(0, 255, 0, 230), f);
    }

    ImGui::Render();
    ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cmd, enc);
    [enc endEncoding];
    [cmd presentDrawable:view.currentDrawable];
    [cmd commit];
}
- (void)mtkView:(MTKView*)v drawableSizeWillChange:(CGSize)s {}
@end

static QBLOverlayWindow* g_win;
static QBLOverlayVC*     g_vc;

void StartOverlay(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        g_win = [[QBLOverlayWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        g_win.windowLevel = UIWindowLevelAlert + 1;
        g_win.backgroundColor = UIColor.clearColor;
        g_win.rootViewController = (g_vc = [QBLOverlayVC new]);
        g_win.hidden = NO;
        NSLog(@"[overlay] started");
    });
}
