"""Grey installer window for the Mac thumb-drive install."""
from __future__ import annotations

import subprocess
import sys
import tkinter as tk
from pathlib import Path
from tkinter import messagebox

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "install-mac.sh"
LOG = Path.home() / "Library" / "MoliBeans" / "install.log"

STEPS = [
    "1   Copy the app and the library",
    "2   Set up Python and Ollama",
    "3   Copy the models",
    "4   Create the Desktop icon",
]


class InstallWindow:
    def __init__(self) -> None:
        self.root = tk.Tk()
        self.root.title("Install Moli Beans")
        self.root.configure(bg="#e6e6e6")
        self.root.resizable(False, False)
        self.root.geometry("420x300")

        tk.Label(
            self.root,
            text="Installing Moli Beans",
            bg="#e6e6e6",
            fg="#282828",
            font=("Helvetica", 16, "bold"),
            anchor="w",
        ).pack(fill="x", padx=18, pady=(14, 8))

        self.boxes: list[tk.Label] = []
        for text in STEPS:
            box = tk.Label(
                self.root,
                text=text,
                bg="#d0d0d0",
                fg="#282828",
                font=("Helvetica", 12),
                anchor="w",
                padx=10,
            )
            box.pack(fill="x", padx=18, pady=3, ipady=4)
            self.boxes.append(box)

        self.status = tk.Label(
            self.root,
            text="Starting...",
            bg="#e6e6e6",
            fg="#282828",
            font=("Helvetica", 12),
            anchor="w",
        )
        self.status.pack(fill="x", padx=18, pady=(10, 4))

        self.bar = tk.Canvas(self.root, width=384, height=18, bg="#d0d0d0", highlightthickness=0)
        self.bar.pack(padx=18, pady=(0, 16))
        self.fill = self.bar.create_rectangle(0, 0, 0, 18, fill="#707070", width=0)

        self.root.after(200, self.start)

    def set_progress(self, step: int, message: str, percent: int) -> None:
        for index, box in enumerate(self.boxes):
            if index < step:
                box.configure(bg="#bebebe")
            elif index == step:
                box.configure(bg="#a0a0a0")
            else:
                box.configure(bg="#d0d0d0")
        self.status.configure(text=message)
        width = max(0, min(384, int(384 * percent / 100)))
        self.bar.coords(self.fill, 0, 0, width, 18)
        self.root.update_idletasks()

    def start(self) -> None:
        LOG.parent.mkdir(parents=True, exist_ok=True)
        try:
            proc = subprocess.Popen(
                ["/bin/bash", str(SCRIPT)],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
            )
        except OSError as exc:
            self.fail(str(exc))
            return

        assert proc.stdout is not None
        last_error = "Install did not finish."
        with LOG.open("a", encoding="utf-8") as log:
            for line in proc.stdout:
                log.write(line)
                log.flush()
                text = line.strip()
                if text.startswith("PROGRESS "):
                    parts = text.split(" ", 3)
                    if len(parts) == 4:
                        self.set_progress(int(parts[1]), parts[3], int(parts[2]))
                elif text.startswith("ERROR "):
                    last_error = text[6:]
                self.root.update()
        code = proc.wait()
        if code == 0:
            self.set_progress(3, "Install finished.", 100)
            for box in self.boxes:
                box.configure(bg="#bebebe")
            messagebox.showinfo(
                "Moli Beans",
                "Install finished.\n\nDouble-click Moli Beans on the Desktop to open it.",
            )
            self.root.destroy()
            return
        self.fail(last_error)

    def fail(self, reason: str) -> None:
        self.status.configure(text="Install did not finish.")
        messagebox.showerror(
            "Moli Beans install did not finish",
            f"{reason}\n\nDetails: {LOG}",
        )
        self.root.destroy()
        sys.exit(1)

    def run(self) -> None:
        self.root.mainloop()


if __name__ == "__main__":
    InstallWindow().run()
