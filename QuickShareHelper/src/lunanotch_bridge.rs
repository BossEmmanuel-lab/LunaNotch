use std::io::{self, Write};
use std::path::PathBuf;

use rqs_lib::channel::{ChannelAction, ChannelDirection, ChannelMessage};
use rqs_lib::{EndpointInfo, OutboundPayload, SendInfo, Visibility, RQS};
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::sync::broadcast;

#[derive(Debug, Deserialize)]
#[serde(tag = "cmd", rename_all = "snake_case")]
enum Command {
    Visibility { visible: bool },
    StartDiscovery,
    StopDiscovery,
    Accept { id: String },
    Reject { id: String },
    Cancel { id: String },
    Send {
        id: String,
        name: String,
        addr: String,
        files: Vec<String>,
    },
    Quit,
}

#[derive(Debug, Serialize)]
#[serde(tag = "event", rename_all = "snake_case")]
enum OutEvent {
    Ready,
    Error { message: String },
    Endpoint {
        id: String,
        name: String,
        ip: String,
        port: String,
        device_type: String,
        present: bool,
    },
    Transfer {
        id: String,
        rtype: String,
        state: String,
        sender: String,
        pin: String,
        files: Vec<String>,
        text: String,
        total_bytes: u64,
        ack_bytes: u64,
        destination: String,
    },
}

fn emit(ev: &OutEvent) {
    if let Ok(line) = serde_json::to_string(ev) {
        let stdout = io::stdout();
        let mut handle = stdout.lock();
        let _ = writeln!(handle, "{}", line);
        let _ = handle.flush();
    }
}

#[tokio::main]
async fn main() -> Result<(), anyhow::Error> {
    let download_dir = std::env::var("LUNANOTCH_QS_DOWNLOAD_DIR")
        .ok()
        .map(PathBuf::from)
        .or_else(|| {
            std::env::var("HOME")
                .ok()
                .map(|h| PathBuf::from(h).join("Downloads"))
        });

    let mut rqs = RQS::new(Visibility::Visible, None, download_dir);
    let (send_tx, _ble_rx) = rqs.run().await?;

    // Forward transfer state events from RQS -> stdout JSON lines
    let mut msg_rx = rqs.message_sender.subscribe();
    tokio::spawn(async move {
        while let Ok(msg) = msg_rx.recv().await {
            if msg.direction != ChannelDirection::LibToFront {
                continue;
            }
            let rtype = msg
                .rtype
                .map(|r| format!("{:?}", r))
                .unwrap_or_else(|| "Inbound".to_string());
            let state = msg
                .state
                .map(|s| format!("{:?}", s))
                .unwrap_or_else(|| "Initial".to_string());
            let meta = msg.meta.unwrap_or_default();
            let sender = meta
                .source
                .map(|s| s.name)
                .unwrap_or_else(|| "Nearby Device".to_string());

            emit(&OutEvent::Transfer {
                id: msg.id,
                rtype,
                state,
                sender,
                pin: meta.pin_code.unwrap_or_default(),
                files: meta.files.unwrap_or_default(),
                text: meta.text_payload.unwrap_or_default(),
                total_bytes: meta.total_bytes,
                ack_bytes: meta.ack_bytes,
                destination: meta.destination.unwrap_or_default(),
            });
        }
    });

    // Forward discovered endpoints -> stdout JSON lines
    let (disc_tx, mut disc_rx) = broadcast::channel::<EndpointInfo>(32);
    tokio::spawn(async move {
        while let Ok(ep) = disc_rx.recv().await {
            let ip = ep.ip.unwrap_or_default();
            let port = ep.port.unwrap_or_default();
            if ip.is_empty() && ep.present.unwrap_or(true) {
                continue;
            }
            emit(&OutEvent::Endpoint {
                id: ep.id,
                name: ep.name.unwrap_or_else(|| "Android Device".to_string()),
                ip,
                port,
                device_type: ep
                    .rtype
                    .map(|t| format!("{:?}", t))
                    .unwrap_or_else(|| "Phone".to_string()),
                present: ep.present.unwrap_or(true),
            });
        }
    });

    emit(&OutEvent::Ready);

    // Read JSON commands from stdin (one per line)
    let stdin = tokio::io::stdin();
    let mut lines = BufReader::new(stdin).lines();

    while let Ok(Some(line)) = lines.next_line().await {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        match serde_json::from_str::<Command>(trimmed) {
            Ok(Command::Visibility { visible }) => {
                rqs.change_visibility(if visible {
                    Visibility::Visible
                } else {
                    Visibility::Invisible
                });
            }
            Ok(Command::StartDiscovery) => {
                let _ = rqs.discovery(disc_tx.clone());
            }
            Ok(Command::StopDiscovery) => {
                rqs.stop_discovery();
            }
            Ok(Command::Accept { id }) => {
                let _ = rqs.message_sender.send(ChannelMessage {
                    id,
                    direction: ChannelDirection::FrontToLib,
                    action: Some(ChannelAction::AcceptTransfer),
                    ..Default::default()
                });
            }
            Ok(Command::Reject { id }) => {
                let _ = rqs.message_sender.send(ChannelMessage {
                    id,
                    direction: ChannelDirection::FrontToLib,
                    action: Some(ChannelAction::RejectTransfer),
                    ..Default::default()
                });
            }
            Ok(Command::Cancel { id }) => {
                let _ = rqs.message_sender.send(ChannelMessage {
                    id,
                    direction: ChannelDirection::FrontToLib,
                    action: Some(ChannelAction::CancelTransfer),
                    ..Default::default()
                });
            }
            Ok(Command::Send {
                id,
                name,
                addr,
                files,
            }) => {
                let info = SendInfo {
                    id,
                    name,
                    addr,
                    ob: OutboundPayload::Files(files),
                };
                if let Err(e) = send_tx.send(info).await {
                    emit(&OutEvent::Error {
                        message: format!("Send failed: {}", e),
                    });
                }
            }
            Ok(Command::Quit) => {
                break;
            }
            Err(e) => {
                emit(&OutEvent::Error {
                    message: format!("Invalid command: {}", e),
                });
            }
        }
    }

    rqs.stop().await;
    Ok(())
}
