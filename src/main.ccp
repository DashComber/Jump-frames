#include <Geode/Geode.hpp>
#include <Geode/modify/GJBaseGameLayer.hpp>
#include <Geode/modify/PlayLayer.hpp>
using namespace geode::prelude;

constexpr int K = 10;
struct Ev { int f; bool down; };

static std::vector<Ev> g_ev;
static std::vector<int> g_jf;
static std::vector<size_t> g_ji;
static std::vector<std::pair<int, CheckpointObject*>> g_base;
static CheckpointObject* g_cpNew = nullptr;
static CheckpointObject* g_cpOld = nullptr;
static int g_fNew = 0, g_fOld = 0;
static bool g_sim = false, g_done = false;

static void setCp(CheckpointObject*& s, CheckpointObject* n) {
    if (n) n->retain();
    if (s) s->release();
    s = n;
}
static void clearAll() {
    g_ev.clear(); g_jf.clear(); g_ji.clear();
    for (auto& b : g_base) if (b.second) b.second->release();
    g_base.clear();
    setCp(g_cpNew, nullptr); setCp(g_cpOld, nullptr);
    g_done = false;
}

class $modify(JFBase, GJBaseGameLayer) {
    void handleButton(bool down, int button, bool p1) {
        if (!g_sim && !g_done && p1 && button == 1 && PlayLayer::get()) {
            int f = m_gameState.m_currentProgress;
            g_ev.push_back({f, down});
            if (down) {
                g_jf.push_back(f);
                g_ji.push_back(g_ev.size() - 1);
                auto cp = g_cpOld ? g_cpOld : g_cpNew;
                int fb = g_cpOld ? g_fOld : g_fNew;
                if (cp) cp->retain();
                g_base.push_back({fb, cp});
            }
        }
        GJBaseGameLayer::handleButton(down, button, p1);
    }
};

static std::string levelKey(GJGameLevel* l) {
    return std::to_string(l->m_levelID.value()) + "_" + std::string(l->m_levelName);
}

static bool run(PlayLayer* pl, CheckpointObject* cp, int fb,
                std::vector<Ev> const& ev, int end) {
    g_sim = true;
    pl->loadFromCheckpoint(cp);
    size_t i = 0;
    while (i < ev.size() && ev[i].f < fb) i++;
    bool ok = true;
    int guard = (end - fb) * 4 + 100;
    while (pl->m_gameState.m_currentProgress < end && guard-- > 0) {
        int p = pl->m_gameState.m_currentProgress;
        while (i < ev.size() && ev[i].f <= p) {
            pl->handleButton(ev[i].down, 1, true);
            i++;
        }
        pl->update(1.f / 240.f);
        if (pl->m_player1->m_isDead) { ok = false; break; }
    }
    g_sim = false;
    return ok;
}

static std::vector<int> computeWidths(PlayLayer* pl) {
    std::vector<int> widths;
    for (size_t j = 0; j < g_jf.size(); j++) {
        auto [fb, cp] = g_base[j];
        size_t e = g_ji[j];
        int f = g_jf[j];
        if (!cp) { widths.push_back(0); continue; }

        auto ok = [&](int d) {
            auto ev = g_ev;
            if (e > 0 && ev[e].f + d <= ev[e - 1].f) return false;
            ev[e].f += d;
            if (e + 1 < ev.size()) {
                ev[e + 1].f += d;
                if (e + 2 < ev.size() && ev[e + 1].f >= ev[e + 2].f) return false;
            }
            return run(pl, cp, fb, ev, f + 60);
        };

        int early = 0, late = 0;
        if (ok(0)) {
            for (int k = 1; k <= K && ok(-k); k++) early = k;
            for (int k = 1; k <= K && ok(k); k++) late = k;
        }
        widths.push_back(early + late);
    }
    return widths;
}

class $modify(JFPlay, PlayLayer) {
    struct Fields {
        std::vector<int> frames, widths;
        CCLabelBMFont* label = nullptr;
    };

    void setupHasCompleted() {
        PlayLayer::setupHasCompleted();
        clearAll();
        auto key = levelKey(m_level);
        m_fields->frames = Mod::get()->getSavedValue<std::vector<int>>("f_" + key);
        m_fields->widths = Mod::get()->getSavedValue<std::vector<int>>("w_" + key);
        if (m_fields->frames.empty() ||
            m_fields->frames.size() != m_fields->widths.size()) return;

        static const float B[9][2] = {{10,1e9f},{8,10},{6,8},{5,6},{4,5},{3,4},{2,3},{1,2},{0,1}};
        static const char* N[9] = {"10+","8-10","6-8","5-6","4-5","3-4","2-3","1-2","0-1"};

        auto root = CCNode::create();
        auto h = CCDirector::get()->getWinSize().height;
        root->setPosition({8.f, h - 14.f});
        root->setZOrder(100);

        auto title = CCLabelBMFont::create("NAN COUNTER", "bigFont.fnt");
        title->setScale(0.35f);
        title->setAnchorPoint({0, .5f});
        root->addChild(title);

        for (int i = 0; i < 9; i++) {
            int c = 0;
            for (int w : m_fields->widths)
                if (w >= B[i][0] && w < B[i][1]) c++;
            auto l = CCLabelBMFont::create(
                fmt::format("{}: {}", N[i], c).c_str(), "bigFont.fnt");
            l->setScale(0.35f);
            l->setAnchorPoint({0, .5f});
            l->setPosition({0, -13.f * (i + 1)});
            root->addChild(l);
        }

        auto lbl = CCLabelBMFont::create("", "bigFont.fnt");
        lbl->setScale(0.4f);
        lbl->setAnchorPoint({0, .5f});
        lbl->setPosition({0, -13.f * 11});
        root->addChild(lbl);
        m_fields->label = lbl;

        addChild(root);
    }

    void resetLevel() {
        PlayLayer::resetLevel();
        if (!g_sim && !g_done) {
            g_ev.clear(); g_jf.clear(); g_ji.clear();
            for (auto& b : g_base) if (b.second) b.second->release();
            g_base.clear();
        }
    }

    void postUpdate(float dt) {
        PlayLayer::postUpdate(dt);
        if (g_sim) return;
        int p = m_gameState.m_currentProgress;

        if (!g_done && p % 12 == 0 && p != g_fNew) {
            setCp(g_cpOld, g_cpNew);
            g_fOld = g_fNew;
            setCp(g_cpNew, createCheckpoint());
            g_fNew = p;
        }

        if (!m_fields->label) return;
        for (size_t i = 0; i < m_fields->frames.size(); i++) {
            if (m_fields->frames[i] > p) {
                m_fields->label->setString(
                    fmt::format("Frames for jump: {}", m_fields->widths[i]).c_str());
                return;
            }
        }
        m_fields->label->setString("Frames for jump: NaN");
    }

    void levelComplete() {
        if (!g_sim && !g_done && !g_jf.empty()) {
            auto fin = createCheckpoint();
            fin->retain();
            auto w = computeWidths(this);
            loadFromCheckpoint(fin);
            fin->release();
            auto key = levelKey(m_level);
            Mod::get()->setSavedValue("f_" + key, g_jf);
            Mod::get()->setSavedValue("w_" + key, w);
            g_done = true;
        }
        PlayLayer::levelComplete();
    }

    void onQuit() {
        clearAll();
        PlayLayer::onQuit();
    }
};
