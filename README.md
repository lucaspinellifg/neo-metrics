<p align="center"><img src="docs/icon.png" width="128" alt="Neo Metrics"></p>

<h1 align="center">Neo Metrics</h1>

<p align="center">
Um widget de desktop pra acompanhar o seu Mac, no estilo dos widgets da Apple.<br>
A desktop widget to keep an eye on your Mac, styled like Apple's own widgets.
</p>

<p align="center"><img src="docs/widget-expanded-pt.png" width="342" alt="Neo Metrics expandido"></p>

[Português](#português) · [English](#english)

---

## Português

O Neo Metrics fica no desktop, junto com os widgets do macOS, e mostra o que importa sem abrir nada:

- **Sempre visível:** temperatura da CPU, uso da CPU, memória RAM e temperatura da bateria.
- **Com um clique, expande** e mostra núcleos, GPU, carga e saúde da bateria, rede, SSD livre e os apps que mais consomem.
- **Apps, não processos:** passe o mouse na linha "Apps" e veja Chrome, Spotify, Claude etc. com CPU e RAM. Os processos auxiliares de cada app entram na conta dele.
- Encaixa na mesma grade dos widgets do macOS e escurece junto com eles quando você está numa janela.
- Configurações simples: abra o app de novo (ou clique com o botão direito no widget) pra ligar e desligar cada item.

### Requisitos

- Mac com chip Apple (M1 ou mais novo)
- macOS 14 Sonoma ou mais novo

### Instalar

1. Baixe o `NeoMetrics.zip` na página de [Releases](../../releases/latest) e abra o arquivo.
2. Arraste o **Neo Metrics** pra pasta **Aplicativos** e abra.
3. O app não é assinado pela Apple, então na primeira vez o macOS bloqueia. Vá em **Ajustes do Sistema > Privacidade e Segurança**, role até o aviso do Neo Metrics e clique em **Abrir Mesmo Assim**.

Pelo Terminal, isso também resolve:

```bash
xattr -dr com.apple.quarantine "/Applications/Neo Metrics.app"
```

### Usar

- **Arrastar:** move o widget, que encaixa na grade.
- **Clique:** expande e recolhe.
- **Clique direito:** configurações, abrir ao iniciar o Mac, voltar pro canto e sair.

### Compilar

Só precisa das Command Line Tools do Xcode:

```bash
./build.sh            # gera build/Neo Metrics.app
./build.sh --install  # compila, copia pra /Applications e abre
```

---

## English

Neo Metrics sits on your desktop next to the macOS widgets and shows what matters at a glance:

- **Always visible:** CPU temperature, CPU usage, memory and battery temperature.
- **Click to expand** for cores, GPU, battery charge and health, network, free SSD and your top apps.
- **Apps, not processes:** hover the "Apps" row to see Chrome, Spotify, Claude and others with CPU and RAM. Helper processes count toward the app they belong to.
- Snaps to the same grid as the macOS widgets and dims with them when you're working in a window.
- Simple settings: open the app again (or right-click the widget) to turn each item on or off.

### Requirements

- Mac with Apple silicon (M1 or later)
- macOS 14 Sonoma or later

### Install

1. Download `NeoMetrics.zip` from [Releases](../../releases/latest) and open it.
2. Drag **Neo Metrics** to **Applications** and open it.
3. The app isn't signed by Apple, so macOS blocks it the first time. Go to **System Settings > Privacy & Security**, scroll to the Neo Metrics message and click **Open Anyway**.

Or from Terminal:

```bash
xattr -dr com.apple.quarantine "/Applications/Neo Metrics.app"
```

### Use

- **Drag** to move; it snaps to the grid.
- **Click** to expand or collapse.
- **Right-click** for settings, open at login, move back to the corner and quit.

### Build

Only the Xcode Command Line Tools are needed:

```bash
./build.sh            # builds build/Neo Metrics.app
./build.sh --install  # builds, copies to /Applications and opens it
```

---

Sensor reading is based on [Stats](https://github.com/exelban/stats) by Serhiy Mytrovtsiy (MIT, see `NeoMetrics/LICENSE-STATS.txt`).

<p align="center">Developed by <b>Neo Co.</b></p>
