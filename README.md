# The Koji Playground

Write [Koji](https://koji-lang.dev) in the browser, run it, and share it with a link. The server is
written in Koji: it serves the page, and compiles and runs each program in a sandbox, with the last
release of the language.

## Running it

With `kojic` on the `PATH` (see [Getting started](https://koji-lang.dev/docs/getting-started.html)),
from the root of the repository:

```sh
kojic run src/server.kj      # http://localhost:8080
kojic test src               # the tests
```

Or in a container, for x86-64 or ARM (`linux/amd64` or `linux/arm64`, the machine's by default):

```sh
docker build -t koji-playground .
docker run --security-opt seccomp=unconfined -p 8080:8080 koji-playground
```

The container is not needed: on a machine of its own, the server runs as a service (see
[Deploying](#deploying)).

## What is here

| Path                | What it is                                                                    |
| ------------------- | ----------------------------------------------------------------------------- |
| `src/playground.kj` | The server: the page, `POST /run`, `GET /health`, its settings and tests.     |
| `src/server.kj`     | Starts it.                                                                    |
| `sandbox/run.sh`    | Compiles or runs one program, with limits and without network.                |
| `static/`           | The page: the editor, the examples and the link to share.                     |
| `deploy/`           | The service of systemd, its installer, its updates and Caddy, for a machine.  |
| `Dockerfile`        | The server, a release of Koji (`KOJI_VERSION`) and the sandbox, in one image. |

`POST /run` takes `{"code": "..."}` and answers with the step it reached (`compile` or `run`), its
exit code, what it wrote, and whether it ran out of time or wrote too much:

```json
{"step": "run", "status": 0, "stdout": "42\n", "stderr": "", "timedOut": false, "cut": false}
```

A shared program travels in the link itself (`#code=`, in base64url), so the server keeps nothing.

## Settings

All from the environment, all optional:

| Variable             | Default                | What it is                                                       |
| -------------------- | ---------------------- | ---------------------------------------------------------------- |
| `PORT`               | `8080`                 | The port.                                                        |
| `KOJIC`              | `kojic`                | The compiler.                                                    |
| `PLAYGROUND_SANDBOX` | `sandbox/run.sh`       | The script that compiles and runs.                               |
| `PLAYGROUND_STATIC`  | `static`               | The files of the page.                                           |
| `PLAYGROUND_WORK`    | `/tmp/koji-playground` | Where each run gets a directory (removed after it).              |
| `PLAYGROUND_RUNS`    | the processors         | Runs at the same time.                                           |
| `PLAYGROUND_QUEUE`   | `8`                    | Runs that wait for a place, in turn; more are told to try later. |
| `PLAYGROUND_SECONDS` | `10`                   | The seconds a program may run.                                   |
| `PLAYGROUND_ORIGIN`  | none                   | A site whose pages may call `/run` (CORS).                       |
| `PLAYGROUND_NETWORK` | `sandbox`              | Who keeps programs off the network: `sandbox` or `host`.         |

The page calls the server it came from. To serve the page from somewhere else (as from the site, at
`koji-lang.dev/playground`), set the server's address in its `<meta name="playground-server">`, and
that site in `PLAYGROUND_ORIGIN`.

## The sandbox

Each program is compiled and run by `sandbox/run.sh`, with:

-   20 seconds to compile and 10 to run (`PLAYGROUND_SECONDS`), then it is killed;
-   512 MB of memory to run (2 GB to compile), 1 MB of output, 256 processes, no core dumps;
-   no variables of the server, no input, and two threads for its tasks;
-   no network: in a user namespace of its own (`PLAYGROUND_NETWORK=sandbox`), or on a machine that
    has no network out (`host`).

The server checks the sandbox before it serves, and does not start where a program could reach the
network. Docker's default seccomp profile does not let a container make a user namespace, so run the
image with a profile that does (as `seccomp=unconfined` above), or on a host that gives it no
network out, with `PLAYGROUND_NETWORK=host`.

These limits keep one program from taking the machine, but a program still sees the files of the
container it runs in. Put nothing in it that a program should not read (no credentials, no
volumes), and give each container a short life, or one run at a time (`PLAYGROUND_RUNS=1`) where the
host starts containers on demand.

On a machine of a fixed size, the runs wait for each other instead of taking more of it: as many
run at once as `PLAYGROUND_RUNS` says (by default, as many as the machine has processors), as many
more wait in the order they came as `PLAYGROUND_QUEUE` says, and any more are told to try again.

## Deploying

On a machine of its own, with any Linux that has systemd (Ubuntu, Debian, Arch...), x86-64 or ARM:
a server in the cloud, or one at home, as an old desktop or a Raspberry Pi. Give it nothing else to
do: it runs the code of strangers. Its kernel must let programs make user namespaces, for the
sandbox: the usual kernels do (on Ubuntu, `deploy/install.sh` allows it), but not hardened ones, as
`linux-hardened` of Arch. The server refuses to start when the sandbox cannot work.

1. Install the playground and the service, with the last version of Koji:

    ```sh
    sudo apt-get install -y git    # on Ubuntu and Debian
    sudo pacman -S --needed git    # on Arch
    git clone https://github.com/koji-language/koji-playground
    cd koji-playground
    sudo deploy/install.sh 0.5.0
    ```

    `deploy/install.sh` puts the release of Koji (checked against its `SHA256SUMS`) in
    `/opt/koji`, the server in `/opt/koji-playground`, and starts the service `koji-playground`,
    as a user of its own that owns nothing. systemd hides from it and its programs the homes and the
    devices, gives them their own `/tmp`, `/var/tmp`, `/dev/shm` and `/run`, and lets them write
    nowhere else (`deploy/koji-playground.service`). The server listens on port 8080, which stays
    closed to the outside: one of the two ways below gives it its address, with HTTPS.

2. Either, on a machine at home, or anywhere without a public IP, a **Cloudflare Tunnel**, which
    opens no port at all and shows nobody the IP of the machine: the machine connects out to
    Cloudflare, which serves the address with HTTPS. The DNS of the domain must be on Cloudflare
    (its free plan). In the dashboard of Cloudflare, under Zero Trust, Networks, Tunnels:

    - Create a tunnel (cloudflared). It shows a token, and the commands to install `cloudflared` as
      a service with it. On Arch, `cloudflared` is a package of its own:

        ```sh
        sudo pacman -S cloudflared
        sudo cloudflared service install <the token of the tunnel>
        ```

    - Give the tunnel a public hostname: `play.koji-lang.dev`, to the service `http://localhost:8080`.

    Or, on a machine with a public IP, **Caddy**, which gets the certificate itself:

    - Open TCP 80 and 443 to the machine: in the firewall of the cloud, or the router at home, and
      on the machine if it has a firewall of its own. On Oracle, in the security list of its subnet,
      and on the machine, whose Ubuntu lets only SSH in:

        ```sh
        sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 80 -j ACCEPT
        sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT
        sudo netfilter-persistent save
        ```

    - Point the address (`play.koji-lang.dev`) at the public IP of the machine, with an A record.
    - Install Caddy with the address:

        ```sh
        sudo apt-get install -y caddy    # on Ubuntu and Debian
        sudo pacman -S caddy             # on Arch
        sudo cp deploy/Caddyfile /etc/caddy/Caddyfile
        sudo systemctl enable caddy
        sudo systemctl reload-or-restart caddy
        ```

The playground updates itself: every hour, the timer `koji-playground-update` runs
`deploy/update.sh`, which pulls the checkout and, when Koji has a new release or the checkout new
commits, installs the playground again through `deploy/install.sh`. A release or a commit the server
does not build with leaves the service as it was. So whoever can push to the branch of the checkout
changes what the machine runs. To update at once: `sudo deploy/update.sh`; to update only by hand:
`sudo systemctl disable --now koji-playground-update.timer`. The logs: `journalctl -u
koji-playground` and `journalctl -u koji-playground-update`.

## License

[Apache 2.0](LICENSE), like Koji.
