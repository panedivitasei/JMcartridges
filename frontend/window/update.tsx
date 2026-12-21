// The update button, shared by the window's header and Options.
import { useState } from "react";
import type { Host } from "./host.ts";
import type { Update } from "./model.ts";
import { TEXT } from "./text.ts";
import { Button } from "./widgets.tsx";

export function UpdateButton({ host, update, onUpdate, detail }: { host: Host; update: Update | undefined; onUpdate: (next: Update) => void; /** Options has room for a line when an install fails. */ detail?: boolean }) {
    const [busy, setBusy] = useState(false);
    if (!update || update.state === "none") return null;
    const ready = update.state === "ready";
    const click = async () => {
        if (ready) return host.restartSteam();
        setBusy(true);
        const next = await host.installUpdate().catch(() => ({ ...update, failed: true }));
        setBusy(false);
        onUpdate(next);
    };
    return (
        <>
            <Button primary small={detail} disabled={busy} onClick={() => void click()}>
                {busy ? TEXT.updating : ready ? TEXT.updateRestart : TEXT.updateAvailable}
            </Button>
            {detail && update.failed && !ready && !busy && <span className="jm-error">{TEXT.updateFailed}</span>}
        </>
    );
}
