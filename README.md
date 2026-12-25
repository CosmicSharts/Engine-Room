<img src="pictures/icon.png" width="96" alt="A brass engine telegraph on a green plate">

# Engine Room

A free activity monitor for Mac: what every program is doing, what it costs, and what you can do about it.
No account, no adverts, no tracking.

**[Download Engine Room](https://github.com/CosmicSharts/Engine-Room/releases/latest)** for Macs with Apple silicon (M1 or later), macOS 14 or later.

![The overview at night: a brass telegraph, liquid in glass tubes for the cores and a jar for the memory](pictures/overview-dark.jpg)

It follows the Mac's light and dark look.

![The overview by day](pictures/overview-light.jpg)

The programs, addresses and figures in these pictures are made up.

This is the first public version. It has been used on one Mac only, a MacBook Pro with an M5 Pro and macOS 27.3. If something looks
wrong on yours, please open an issue and say which Mac and which macOS you have.

## Starting it for the first time

Engine Room is not registered with Apple, so the Mac asks once whether you trust it.

1. Open `Engine-Room-…-Mac.dmg` and drag Engine Room to Applications.
2. Open it. When the Mac refuses, press **Done**.
3. Go to System Settings > Privacy & Security, scroll down and press **Open Anyway**.

It does not ask for an administrator password to look. macOS asks for one only if you want to stop somebody else's program.

## What it shows

![The processes, with the scripts under their own names](pictures/processes.jpg)

- **Overview:** the dial, the processor cores, graphics, memory, storage and network at work, who uses most of each, and a short
  list of things worth knowing.
- **Processes:** every app and script by a name you recognize, with everything it started kept together. A script goes by its own
  name and folder, not "python".
- **CPU, Memory, GPU, Energy, Disk, Network:** one page each, with the last minutes and what is behind them.
- **Ports:** which program listens where, and who is connected.
- **History:** up to days back, with what started, ended, crashed or stopped responding.
- **Startup:** what starts by itself, when, how often, and what it has cost since you logged in.
- **Measure:** what one piece of work costs from start to finish: time, processor, graphics, energy, memory, disk and network. Choose
  two runs to compare them.

![Two runs of the same script, compared](pictures/measure.jpg)

## Finding your way

- **Cmd+K** finds a page, an app, a process or a port. "quit", "pause" or "slow" beside a name says what to do with it, and
  "kill 3000" means whatever listens on that port.
- Right-click anything for what can be done with it: quit, pause, keep off the fast cores, keep the Mac awake until it ends, tell me
  when it ends, measure it.
- Drop a file, folder or disk on the window to see what is using it.
- It can also show its dial in the menu bar and the Dock, and a small one that stays on top of other windows.

## What it uses itself

On the M5 Pro, with the Mac very busy: about 4% of one core with the overview open and 0.7% with the window closed. Memory was
between 32 and 88 MB.

## Your privacy

Engine Room sends nothing anywhere of its own accord. Its history stays on your Mac, in
`~/Library/Application Support/Engine Room`. Two things use the network, and only when you choose them: "Look up names" on the
Network page asks your name server who an address belongs to, and "Look It Up Online" opens a web search with the program's name.

## How to read the figures

- 100% of processor time is one core, as in Activity Monitor. A Mac with 10 cores makes 1000%.
- `kernel_task` reads some 10 to 17% lower than in `top`: macOS gives its full figure only to administrators.
- A program's energy is what its processor and graphics work took. The whole Mac's is everything the Mac draws, so the programs do
  not add up to it.
- "Belongs to no program" is traffic or work that macOS does not put down to anybody.
- "Who is using this" shows only what your own account may see, and leaves Engine Room itself out.

## Not tried yet

- Other Macs and other versions of macOS. There is no version for Intel Macs.
- A program that has really stopped responding; only a pretended one.
- Switching a startup job off and on again by hand, real notifications, and the password question for somebody else's program.

## Say thank you

Engine Room is free, and every part of it works whether you pay or not. If it's useful to you, you can
**[pay what you like for it by card](https://buy.stripe.com/7sY9AU05e2sGfv57ge6g801)**. The payment page is run by Stripe
and shows the name Taleform, so you know you are in the right place.

Or with crypto. Please send only the coins named, on the network named; anything else may be lost.

| Network | Coins | Address |
| --- | --- | --- |
| Bitcoin | BTC | `bc1q486jkaep9cjgvyp7rwn0g5f9r0zcdqcfcv67ht` |
| Ethereum | ETH, USDT (ERC-20) | `0x90183D6908d71e5cBDe53da3AD175Ae2974378Ef` |
| Tron | TRX, USDT (TRC-20) | `TVHN8NK5Yc2WmqJWqx2hpYbt5vsA9wmDe5` |
| BNB Smart Chain | BNB | `0x69fAdeaa2Bb606c4B4161ff9DC466eb43B170519` |
| Solana | SOL | `4D3SNoeKMJE2kirRt6hA6hMzwWTmeQX7XcvVPoLiWdUk` |

## Building it yourself

`./build.sh` makes `Engine Room.app` beside it. It needs Xcode. The compiling goes on in `~/Library/Caches/EngineRoomBuild`, which
can be deleted at any time. `Sources` holds the app, `Art` the scripts for Blender that make the photo-real parts, and `Resources`
the finished parts.

## License

Engine Room is free to use, change and share under the [MIT](LICENSE-MIT) or the [Apache 2.0](LICENSE-APACHE) license, whichever
you prefer. It is not connected with Apple. Mac, macOS and Activity Monitor are Apple's names.
