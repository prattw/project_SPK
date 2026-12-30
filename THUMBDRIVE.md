# Put Moli Beans on a thumb drive

This builds a folder you can copy onto a thumb drive. A field laptop can
install it with no internet and no API key. The folder includes:

- the app
- the document library and its search index
- Python, Ollama, the local models, and the Python packages

The laptop that builds the folder needs internet once, so it can download
those install files. The laptops that receive the drive do not.

The folder does not include your `.env` or any cloud API key. Chat, search,
and scanned-page reading all use the models copied onto the laptop.

## Build the folder

Stop Moli Beans first. Then, inside Ubuntu:

```bash
cd ~/Deployment-Laptop
git fetch origin
git checkout cursor/thumbdrive-package-a548
git pull
./scripts/thumbdrive/package.sh
```

The script looks for the search index in `chroma_db_local` and for the
documents in these folders:

- `data_local`
- `/mnt/c/Users/<you>/Documents/Master Library`
- `/mnt/c/Users/<you>/Documents/Textbooks`

If the Master Library is somewhere else:

```bash
MOLI_LIBRARY="/mnt/c/Users/CYRUS/Documents/Master Library" ./scripts/thumbdrive/package.sh
```

That creates `dist/MoliBeans` and prints its size.

## Copy it to the drive

Format the thumb drive as **exFAT**. The drive must be larger than the
folder the script printed. A library plus the local models is usually tens
of gigabytes, so use a 64 GB drive or larger.

Copy the whole `MoliBeans` folder onto the drive. From Windows File
Explorer, the folder is at:

```text
\\wsl.localhost\Ubuntu\home\cyrus\Deployment-Laptop\dist\MoliBeans
```

## What the other person does

The drive's `README.txt` is the instruction sheet. In short:

- Windows: double-click `Install on Windows.bat`
- Mac: double-click `Install on Mac.command`

A grey window shows four steps and a status bar. If the install fails, a
message says why.

The install copies the library onto that laptop. After that, the Desktop
icon opens the app with no internet connection.

Windows installs do not use WSL. Your own laptop can keep using the WSL
shortcut you already have.

## What the laptop needs

- Windows 10/11 or an Apple Silicon Mac (M1 or newer) running macOS 13 or newer
- Intel Macs are not included. Current builds of a required Python package no longer ship Intel Mac versions.
- 16 GB of memory is the comfortable size; 8 GB uses the smaller chat model
- Free disk space for the library, about 15 GB of models, and the app
