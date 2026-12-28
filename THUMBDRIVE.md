# Put Moli Beans on a thumb drive

This builds a folder you can copy onto a thumb drive. Someone in the office
plugs the drive into their own Windows or Mac laptop, runs one installer,
and gets a Desktop icon. The app, the model, and anything they upload stay
on that laptop.

It does **not** copy your documents or your search index. Each laptop starts
empty. It also does not copy your `.env` or any API key.

## Build the folder

On your laptop, inside Ubuntu:

```bash
cd ~/Deployment-Laptop
git fetch origin
git checkout cursor/thumbdrive-package-a548
git pull
./scripts/thumbdrive/package.sh
```

That creates `dist/MoliBeans`.

## Copy it to the drive

Format the thumb drive as **exFAT**. FAT32 cannot hold some of the files,
and a Mac cannot write a Windows NTFS drive without extra software.

Copy the whole `MoliBeans` folder onto the drive. From Windows File
Explorer, the folder is at:

```text
\\wsl.localhost\Ubuntu\home\cyrus\Deployment-Laptop\dist\MoliBeans
```

## What the other person does

The drive's `README.txt` is the instruction sheet. In short:

- Windows: double-click `Install on Windows.bat`
- Mac: double-click `Install on Mac.command`

The first install needs internet, because it downloads the local models
(several gigabytes). After that, the Desktop icon opens the app.

Windows installs do **not** use WSL. That is intentional: office laptops
should not need a Linux setup. Your own laptop can keep using the WSL
shortcut you already have.

## What the laptop needs

- Windows 10/11 or a reasonably current Mac
- 16 GB of memory is the comfortable size; 8 GB installs a smaller chat model
- About 15 GB of free disk
- Internet once, for Python packages, Ollama, and the models
