// The Options card: the window's theme, and the settings few people change.
import type { Host } from "./host.ts";
import type { State, Update } from "./model.ts";
import { TEXT } from "./text.ts";
import { UpdateButton } from "./update.tsx";
import { Button, Check, Overlay, Section, Segments, TextInput } from "./widgets.tsx";

export function Options({
    host,
    state,
    update,
    onState,
    onUpdate,
    onClose,
}: {
    host: Host;
    state: State;
    update: Update | undefined;
    onState: (next: State) => void;
    onUpdate: (next: Update) => void;
    onClose: () => void;
}) {
    const change = async (theme: "light" | "dark") => {
        onState({ ...state, prefs: { ...state.prefs, theme } });
        await host.setTheme(theme).catch(() => undefined);
    };
    const showInfo = async (on: boolean) => {
        onState({ ...state, prefs: { ...state.prefs, showInfo: on } });
        await host.setShowInfo(on).catch(() => undefined);
    };

    const achievements = async (on: boolean) => {
        onState({ ...state, prefs: { ...state.prefs, achievements: on } });
        await host.setAchievements(on).catch(() => undefined);
    };

    const bestVideo = async (on: boolean) => {
        onState({ ...state, prefs: { ...state.prefs, bestVideo: on } });
        await host.setBestVideo(on).catch(() => undefined);
    };

    const checkUpdates = async (on: boolean) => {
        onState({ ...state, prefs: { ...state.prefs, checkUpdates: on } });
        await host.setCheckUpdates(on).then(onUpdate, () => undefined);
    };

    const autoUpdate = async (on: boolean) => {
        onState({ ...state, prefs: { ...state.prefs, autoUpdate: on } });
        await host.setAutoUpdate(on).then(onUpdate, () => undefined);
    };

    // Digits only; an empty field is no limit.
    const limit = async (typed: string) => {
        const digits = typed.replace(/\D/g, "").slice(0, 5);
        const descLimit = digits === "" ? 0 : Number(digits);
        if (descLimit === state.prefs.descLimit) return;
        onState({ ...state, prefs: { ...state.prefs, descLimit } });
        await host.setDescLimit(descLimit).catch(() => undefined);
    };

    return (
        <Overlay
            title={TEXT.optionsTitle}
            narrow
            onClose={onClose}
            foot={
                <>
                    <span className="jm-grow" />
                    <Button onClick={onClose}>{TEXT.close}</Button>
                </>
            }
        >
            <div className="jm-opt-row">
                <span className="jm-opt-name">{TEXT.theme}</span>
                <Segments<"light" | "dark">
                    plain
                    value={state.prefs.theme}
                    options={[
                        { id: "light", label: TEXT.themeLight },
                        { id: "dark", label: TEXT.themeDark },
                    ]}
                    onChange={(theme) => void change(theme)}
                />
            </div>
            {update && update.current !== "" && (
                <div className="jm-opt-row">
                    <span className="jm-opt-name">{TEXT.version(update.current)}</span>
                    <UpdateButton detail host={host} update={update} onUpdate={onUpdate} />
                </div>
            )}
            <Section title={TEXT.advanced}>
                <div className="jm-opt-row">
                    <Check on={state.prefs.showInfo} label={TEXT.showInfo} onChange={(on) => void showInfo(on)} />
                </div>
                <div className="jm-opt-row">
                    <Check on={state.prefs.achievements} label={TEXT.showAchievements} onChange={(on) => void achievements(on)} />
                </div>
                <div className="jm-opt-row">
                    <Check on={state.prefs.bestVideo} label={TEXT.bestVideo} onChange={(on) => void bestVideo(on)} />
                </div>
                <div className="jm-opt-row">
                    <Check on={state.prefs.checkUpdates} label={TEXT.checkUpdates} onChange={(on) => void checkUpdates(on)} />
                </div>
                <div className="jm-opt-row">
                    <Check on={state.prefs.autoUpdate} label={TEXT.autoUpdate} disabled={!state.prefs.checkUpdates} onChange={(on) => void autoUpdate(on)} />
                </div>
                <div className="jm-opt-row">
                    <span className="jm-opt-name">{TEXT.descLimit}</span>
                    <TextInput className="jm-short" value={state.prefs.descLimit > 0 ? String(state.prefs.descLimit) : ""} onChange={(typed) => void limit(typed)} />
                </div>
            </Section>
        </Overlay>
    );
}
