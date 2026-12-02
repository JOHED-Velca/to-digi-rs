use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;
use std::time::Duration;

use ratatui::layout::{Alignment, Constraint, Direction, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Borders, Clear, Gauge, List, ListItem, Paragraph, Wrap};

use crate::config::AppConfig;
use crate::digiweb::preflight::{AuthenticationReadinessStatus, ReadinessResult};

use super::app::TerminalApp;
use super::model::{
    CANONICAL_MDB_DISPLAY_PATH, DetailsContext, ImportSummaryView, InputMode, LogoMode, Screen,
};
pub(super) fn render_app(frame: &mut ratatui::Frame<'_>, app: &TerminalApp) {
    let area = frame.area();
    frame.render_widget(Clear, area);
    if area.width < 46 || area.height < 12 {
        let text = vec![
            Line::from("to-digi-rs"),
            Line::from("Terminal too small."),
            Line::from("Use 80x24 or larger."),
        ];
        frame.render_widget(
            Paragraph::new(text)
                .block(Block::default().borders(Borders::ALL))
                .alignment(Alignment::Center),
            area,
        );
        return;
    }

    let chunks = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(if app.screen == Screen::Main { 8 } else { 3 }),
            Constraint::Min(8),
            Constraint::Length(1),
        ])
        .split(area);

    render_header(frame, chunks[0], app.screen, area.width);
    render_screen(frame, chunks[1], app);
    frame.render_widget(
        Paragraph::new(footer_text(app))
            .style(secondary_style())
            .alignment(Alignment::Center),
        chunks[2],
    );
}

fn render_header(frame: &mut ratatui::Frame<'_>, area: Rect, screen: Screen, width: u16) {
    let no_color = std::env::var_os("NO_COLOR").is_some();
    if screen == Screen::Main {
        let lines = logo_lines(if width < 74 {
            LogoMode::Compact
        } else {
            LogoMode::Full
        });
        let styled = lines
            .into_iter()
            .map(|line| {
                if no_color {
                    Line::from(line)
                } else {
                    Line::from(Span::styled(
                        line,
                        Style::default()
                            .fg(Color::Cyan)
                            .add_modifier(Modifier::BOLD),
                    ))
                }
            })
            .collect::<Vec<_>>();
        frame.render_widget(
            Paragraph::new(styled)
                .block(Block::default().borders(Borders::ALL))
                .alignment(Alignment::Center),
            area,
        );
    } else {
        frame.render_widget(
            Paragraph::new(screen.title())
                .block(Block::default().borders(Borders::ALL))
                .alignment(Alignment::Center)
                .style(Style::default().add_modifier(Modifier::BOLD)),
            area,
        );
    }
}

fn render_screen(frame: &mut ratatui::Frame<'_>, area: Rect, app: &TerminalApp) {
    let panels = Layout::default()
        .direction(Direction::Horizontal)
        .constraints([Constraint::Percentage(58), Constraint::Percentage(42)])
        .split(area);
    let body_width = panels[0].width.saturating_sub(4);
    let body = if let Some(message) = &app.busy_message {
        vec![Line::from(message.clone())]
    } else if let Some(mode) = app.input_mode {
        render_input_body(app, mode)
    } else {
        match app.screen {
            Screen::Main => vec![Line::from("Choose a workflow.")],
            Screen::DeploymentCheck => render_deployment_body(app),
            Screen::DigiwebConfig => render_config_body(app),
            Screen::Profile => vec![
                Line::from(format!(
                    "Active profile: {}",
                    app.selected_profile.as_deref().unwrap_or("Generic")
                )),
                Line::from("Bigway - customer-specific nutrition and sanitization mappings."),
                Line::from(
                    "Starsky - field defaults and 02 prefix repair for legacy PLU barcodes.",
                ),
            ],
            Screen::BarcodeSetup => render_barcode_setup(app),
            Screen::Analysis => render_analysis_body(app, body_width),
            Screen::Diagnostics => render_diagnostics_body(app),
            Screen::References => vec![
                Line::from("Have these been checked in DIGIweb?"),
                Line::from(""),
            ],
            Screen::ReadinessReady => render_readiness_body(app),
            Screen::StoreSelection => vec![
                Line::from("Choose the store that will receive every PLU in this import."),
                Line::from("The configured store is highlighted when it is active."),
            ],
            Screen::DryRun => render_dry_run_body(app),
            Screen::SinglePlu => vec![Line::from(
                "Choose one live PLU test before considering a full import.",
            )],
            Screen::FullImportErrorHandling => render_error_handling_body(app),
            Screen::FullImportConfirm => render_full_import_confirm_body(app),
            Screen::FullImportProgress => render_full_import_progress_body(app),
            Screen::Completion => render_completion_body(app),
            Screen::Version => vec![
                Line::from(format!(
                    "Image: {}",
                    crate::deployment::default_image_reference()
                )),
                Line::from("On host: ./to-digi.sh update"),
                Line::from("On host: ./to-digi.sh cleanup_images"),
                Line::from("Purpose: one-shot MDB → DIGIweb PLU import"),
                Line::from("Source: ~/digi/plu.mdb"),
                Line::from(format!("Target: {}", configured_target())),
                Line::from("Artifacts: logs, reports, recovery manifest"),
                Line::from("Safety: ambiguous submissions are never blindly retried."),
                Line::from(""),
                Line::from("Guided Import → Deployment Check"),
                Line::from("→ DIGIweb Configuration → Profile → Barcodes"),
                Line::from("→ MDB Analysis → Diagnostics"),
                Line::from("→ Confirm References → Readiness Verification"),
                Line::from("→ Dry Run → Single-PLU Live Test"),
                Line::from("→ Error Handling → Full Import"),
                Line::from("→ Review Results"),
            ],
            Screen::Details => render_details_body(app, body_width),
            Screen::Error => render_error_body(app),
        }
    };
    let body = if app.busy_message.is_none()
        && app.input_mode.is_none()
        && app.screen == Screen::References
    {
        let mut lines = body;
        lines.extend(reference_lines_from_analysis(app, body_width));
        lines.push(Line::from(""));
        lines.push(Line::from("No is selected by default."));
        lines
    } else {
        body
    };

    frame.render_widget(
        Paragraph::new(body)
            .block(
                Block::default()
                    .borders(Borders::ALL)
                    .title(app.screen.title()),
            )
            .wrap(Wrap { trim: false })
            .scroll(if app.screen == Screen::Details {
                (app.details_scroll, 0)
            } else {
                (0, 0)
            }),
        panels[0],
    );
    render_menu(frame, panels[1], app);

    if app.screen == Screen::FullImportProgress {
        let ratio = app
            .import_progress
            .as_ref()
            .map(|snapshot| (snapshot.percent() / 100.0).clamp(0.0, 1.0))
            .unwrap_or(0.0);
        let label = app
            .import_progress
            .as_ref()
            .map(|snapshot| format!("{:.1}%", snapshot.percent()))
            .unwrap_or_else(|| "0.0%".to_string());
        frame.render_widget(
            Gauge::default()
                .ratio(ratio)
                .style(Style::default().fg(Color::Cyan))
                .label(label),
            body_area(panels[0]),
        );
    }
}

fn render_barcode_setup(app: &TerminalApp) -> Vec<Line<'static>> {
    let current = match AppConfig::load(Path::new("config.toml")) {
        Ok(config) if config.mapping.plu_barcode_template.is_empty() => {
            "Profile defaults".to_string()
        }
        Ok(config) => config.mapping.plu_barcode_template,
        Err(_) => "Configuration unavailable".to_string(),
    };
    let mut lines = vec![Line::from(format!("Installation rule: {current}"))];
    match app.barcode_draft.as_deref() {
        Some("") => lines.push(Line::from("Proposed rule: Profile defaults")),
        Some(template) => {
            lines.push(Line::from(format!("Example: {}", app.input_buffer)));
            lines.push(Line::from(format!("Proposed rule: {template}")));
            lines.push(Line::from("# represents a zero-padded PLU digit."));
        }
        None => lines.push(Line::from(
            "Use a known working seven- or eight-digit PLU barcode.",
        )),
    }
    lines.push(Line::from(
        "The saved rule applies to all stores in this installation.",
    ));
    lines
}

fn render_input_body(app: &TerminalApp, mode: InputMode) -> Vec<Line<'static>> {
    let title = match mode {
        InputMode::DigiwebHost => "DIGIweb Host",
        InputMode::Secret => "Client Secret",
        InputMode::BarcodeExample => "Enter PLU and working barcode, e.g. 37 0200037",
        InputMode::DryRunPlu | InputMode::LivePlu => "Specific PLU",
    };
    let prompt = match mode {
        InputMode::DigiwebHost => "Enter save    Esc cancel",
        InputMode::Secret => "Enter save    Esc cancel",
        InputMode::BarcodeExample => "Enter preview    Esc cancel",
        InputMode::DryRunPlu | InputMode::LivePlu => "Enter run    Esc cancel",
    };
    let display_value = if mode == InputMode::Secret {
        if app.input_buffer.is_empty() {
            String::new()
        } else {
            "********".to_string()
        }
    } else {
        app.input_buffer.clone()
    };
    let mut lines = vec![
        heading_line(title),
        Line::from(""),
        Line::from(format!("> {display_value}")),
        Line::from(""),
        Line::from(prompt.to_string()),
    ];
    if let Some(error) = &app.input_error {
        lines.push(Line::from(""));
        lines.push(Line::from(format!("ERROR {error}")));
    }
    lines
}

fn render_deployment_body(app: &TerminalApp) -> Vec<Line<'static>> {
    match &app.deployment {
        Some(summary) => {
            if summary.mdb_found {
                vec![
                    status_line(true, CANONICAL_MDB_DISPLAY_PATH, "Found"),
                    status_line(
                        summary.config_ready,
                        "Config",
                        if summary.config_ready {
                            "Ready"
                        } else if summary.config_error.is_some() {
                            "Unreadable"
                        } else {
                            "Missing"
                        },
                    ),
                    status_line(
                        summary.profiles_ready,
                        "Profiles",
                        if summary.profiles_ready {
                            "Ready"
                        } else {
                            "Missing"
                        },
                    ),
                    summary
                        .config_error
                        .as_ref()
                        .map(|error| Line::from(format!("Config error: {error}")))
                        .unwrap_or_else(|| Line::from("")),
                ]
            } else {
                vec![
                    Line::from("MDB not found"),
                    Line::from(""),
                    Line::from("Expected:"),
                    Line::from(CANONICAL_MDB_DISPLAY_PATH),
                ]
            }
        }
        None => vec![Line::from("Press Check Again to inspect deployment.")],
    }
}

fn render_error_body(app: &TerminalApp) -> Vec<Line<'static>> {
    vec![
        heading_line(
            app.error_operation
                .clone()
                .unwrap_or_else(|| "Operation failed".to_string()),
        ),
        Line::from(""),
        Line::from(
            app.error_message
                .clone()
                .unwrap_or_else(|| "The operation failed.".to_string()),
        ),
    ]
}

fn render_config_body(app: &TerminalApp) -> Vec<Line<'static>> {
    let Ok(config) = AppConfig::load(Path::new("config.toml")) else {
        return vec![
            Line::from("Configuration is missing or unreadable."),
            Line::from("Fix config.toml and try again."),
        ];
    };
    let secret_configured = !config.digiweb.client_secret.trim().is_empty()
        && config.digiweb.client_secret.trim() != "CHANGE_ME";
    let mut lines = vec![
        heading_line("DIGIweb Host:"),
        value_line(format!(
            "  {}",
            host_from_base_url(&config.digiweb.base_url)
        )),
        Line::from(""),
        heading_line("Client ID:"),
        value_line(format!("  {}", config.digiweb.client_id)),
        Line::from(""),
        heading_line("Client Secret:"),
        status_line(
            secret_configured,
            "Client Secret",
            if secret_configured {
                "Configured"
            } else {
                "Missing"
            },
        ),
        Line::from(""),
        heading_line("Configured store preference:"),
        value_line(format!("  {}", config.digiweb.store_number)),
    ];
    if let Some(message) = &app.status_message {
        lines.push(Line::from(""));
        lines.push(Line::from(message.clone()));
    }
    lines
}

fn host_from_base_url(value: &str) -> String {
    reqwest::Url::parse(value)
        .ok()
        .and_then(|url| url.host_str().map(ToString::to_string))
        .unwrap_or_else(|| value.to_string())
}

fn render_analysis_body(app: &TerminalApp, width: u16) -> Vec<Line<'static>> {
    let Some(summary) = &app.analysis else {
        return vec![Line::from("Analysis has not run yet.")];
    };
    let mut lines = vec![
        Line::from(format!("Source PLUs:  {}", summary.source_plus)),
        Line::from(format!("Eligible:     {}", summary.eligible)),
        Line::from(format!("Excluded:     {}", summary.excluded)),
        Line::from(""),
    ];
    lines.extend(reference_lines(
        &summary.departments,
        &summary.groups,
        &summary.label_formats,
        width,
    ));
    if summary.excluded > 0 {
        lines.push(Line::from(""));
        lines.push(Line::from(format!(
            "WARN {} records excluded",
            summary.excluded
        )));
    }
    lines
}

fn render_diagnostics_body(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(summary) = &app.diagnostics else {
        return vec![Line::from("Diagnostics have not run yet.")];
    };
    vec![
        status_line(
            summary.missing_name_count == 0,
            "Missing PLU name",
            &summary.missing_name_count.to_string(),
        ),
        status_line(
            summary.duplicate_barcode_count == 0,
            "Duplicate barcode",
            &summary.duplicate_barcode_count.to_string(),
        ),
        Line::from(""),
        Line::from(format!("Eligible                   {}", summary.eligible)),
        Line::from(format!("Excluded                   {}", summary.excluded)),
        Line::from(format!(
            "Problem PLUs               {}",
            summary.problem_count
        )),
    ]
}

fn reference_lines_from_analysis(app: &TerminalApp, width: u16) -> Vec<Line<'static>> {
    app.analysis
        .as_ref()
        .map(|summary| {
            reference_lines(
                &summary.departments,
                &summary.groups,
                &summary.label_formats,
                width,
            )
        })
        .unwrap_or_else(|| vec![Line::from("Run analysis first.")])
}

fn render_readiness_body(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(summary) = &app.readiness else {
        return vec![
            heading_line("Readiness"),
            Line::from(""),
            Line::from("No readiness check has been run."),
        ];
    };
    let mut lines = vec![
        status_line(true, "Configuration", "Checked"),
        status_line(true, "MDB", CANONICAL_MDB_DISPLAY_PATH),
        status_line(
            summary.unverified_references == 0,
            "References confirmed",
            if summary.unverified_references == 0 {
                "OK"
            } else {
                "Incomplete"
            },
        ),
        status_line(
            summary.authentication == AuthenticationReadinessStatus::Passed,
            "Authentication",
            summary.authentication.as_str(),
        ),
        Line::from(""),
        status_value_line(summary.readiness.as_str()),
        Line::from(format!("Eligible {}", summary.eligible)),
        Line::from(format!("Excluded {}", summary.excluded)),
    ];
    if summary.readiness == ReadinessResult::NotReady {
        lines.push(Line::from("Live import is blocked."));
    }
    if let Some(error) = &summary.store_error {
        lines.push(Line::from(format!("Store: {error}")));
    } else if summary.store_selection_required {
        lines.push(Line::from(format!(
            "Destination: choose 1 of {} active stores",
            summary.available_stores.len()
        )));
    } else if let Some(number) = summary.selected_store_number {
        let label = summary
            .available_stores
            .iter()
            .find(|store| store.number == number)
            .map(|store| store.label())
            .unwrap_or_else(|| format!("Store {number}"));
        lines.push(Line::from(format!("Destination: {label} (automatic)")));
    }
    lines
}

fn render_dry_run_body(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(summary) = &app.dry_run else {
        return vec![Line::from(
            "First valid uses --test. Specific PLU uses exact --plu. All eligible submits zero API writes.",
        )];
    };
    let mut lines = Vec::new();
    if let Some(plu) = summary.selected_plu {
        lines.push(Line::from(format!("PLU {plu}")));
        if let Some(barcode) = &summary.sample_barcode {
            lines.push(Line::from(format!("Outgoing barcode: {barcode}")));
        }
        lines.push(Line::from(""));
    }
    lines.push(status_line(
        summary.success,
        "Payload valid",
        if summary.success { "OK" } else { "Review" },
    ));
    lines.push(status_line(
        summary.api_write_requests == 0,
        "No API writes",
        "0",
    ));
    lines.push(Line::from(""));
    lines.push(Line::from(format!("Selected {}", summary.selected)));
    lines.push(Line::from(format!("Would submit {}", summary.would_submit)));
    lines.push(Line::from(format!(
        "Outgoing barcode changes: {}",
        summary.barcode_changes
    )));
    lines.push(Line::from(format!("Eligible {}", summary.eligible)));
    lines.push(Line::from(format!("Excluded {}", summary.excluded)));
    lines
}

fn render_full_import_confirm_body(app: &TerminalApp) -> Vec<Line<'static>> {
    let config = AppConfig::load(Path::new("config.toml"));
    let host = config
        .as_ref()
        .map(|config| host_from_base_url(&config.digiweb.base_url))
        .unwrap_or_else(|_| "unavailable".to_string());
    let is_single = app.live_selection.is_some();
    let mut lines = vec![
        Line::from(if is_single {
            "Live Import"
        } else {
            "Full Import"
        }),
        Line::from(""),
        Line::from(format!("DIGIweb Host: {}", host)),
        Line::from(format!(
            "Profile:     {}",
            app.selected_profile.as_deref().unwrap_or("Generic")
        )),
    ];
    if let Some(store_number) = app.selected_store_number {
        lines.push(Line::from(format!("Store:       {store_number}")));
    }
    if let Some(analysis) = &app.analysis {
        lines.push(Line::from(format!("Eligible:    {}", analysis.eligible)));
        lines.push(Line::from(format!("Excluded:    {}", analysis.excluded)));
    }
    if let Some(selection) = app.live_selection {
        if let Some(plu) = selection.requested_plu {
            lines.push(Line::from(format!("PLU:         {plu}")));
        } else if selection.test_mode {
            lines.push(Line::from("PLU:         First valid"));
        }
    }
    if !is_single {
        lines.push(Line::from(format!(
            "PLU errors:  {}",
            if app.full_import_continue_on_error {
                "Continue after individual errors"
            } else {
                "Stop at first error"
            }
        )));
    }
    lines.push(Line::from(""));
    lines.push(Line::from("This will modify DIGIweb."));
    lines.push(Line::from("Cancel is selected by default."));
    lines
}

fn render_error_handling_body(app: &TerminalApp) -> Vec<Line<'static>> {
    vec![
        heading_line("Full Import Error Handling"),
        Line::from(""),
        Line::from("Choose how individual PLU processing failures are handled."),
        Line::from(""),
        status_line(
            app.full_import_continue_on_error,
            "Default",
            "Continue after individual PLU errors",
        ),
        Line::from(""),
        Line::from("Authentication, configuration, readiness, durability, and"),
        Line::from("ambiguous-submission failures still stop the import safely."),
        Line::from("Failed PLUs are recorded and are not retried automatically."),
    ]
}

pub(super) fn render_full_import_progress_body(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(snapshot) = &app.import_progress else {
        return vec![
            Line::from("Full Import"),
            Line::from(""),
            Line::from("Starting importer..."),
        ];
    };
    vec![
        Line::from("Full Import"),
        Line::from(""),
        Line::from(format!(
            "{}/{} ({:.1}%)",
            snapshot.completed,
            snapshot.selected,
            snapshot.percent()
        )),
        Line::from(""),
        status_line(true, "Successful", &snapshot.success.to_string()),
        status_line(snapshot.failed == 0, "Failed", &snapshot.failed.to_string()),
        status_line(
            snapshot.unknown == 0,
            "Unknown",
            &snapshot.unknown.to_string(),
        ),
        Line::from(format!("Active {}", snapshot.active)),
        Line::from(format!("Remaining {}", snapshot.remaining)),
        Line::from(format!("{:.1} PLUs/s", snapshot.rate_per_second())),
        Line::from(format!(
            "{} elapsed",
            format_progress_duration(snapshot.elapsed)
        )),
        Line::from(format!(
            "{} remaining",
            snapshot
                .eta()
                .map(format_progress_duration)
                .unwrap_or_else(|| "--:--".to_string())
        )),
    ]
}

fn render_completion_body(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(summary) = &app.import_result else {
        return vec![Line::from("No import result is available.")];
    };
    if app.last_live_import_was_single {
        let plu = summary
            .selected_plu
            .map(|plu| plu.to_string())
            .unwrap_or_else(|| "selected".to_string());
        let mut lines = vec![
            Line::from(format!("PLU {plu}")),
            Line::from(""),
            status_line(
                summary.failed == 0 && summary.unknown == 0,
                if summary.failed == 0 && summary.unknown == 0 {
                    "Import successful"
                } else {
                    "Import needs review"
                },
                summary.status.as_str(),
            ),
            Line::from(format!("Submitted {}", summary.submitted)),
            Line::from(format!("Successful {}", summary.succeeded)),
            Line::from(format!("Failed {}", summary.failed)),
            Line::from(format!("Unknown {}", summary.unknown)),
        ];
        lines.extend(manual_check_lines(summary));
        lines.extend(artifact_lines(summary));
        return lines;
    }
    let mut lines = vec![
        Line::from(
            if summary.failed == 0 && summary.unknown == 0 && summary.not_attempted == 0 {
                "Import Complete"
            } else {
                "Import Completed With Issues"
            },
        ),
        Line::from(""),
        status_line(true, "Successful", &summary.succeeded.to_string()),
        status_line(summary.failed == 0, "Failed", &summary.failed.to_string()),
        status_line(
            summary.unknown == 0,
            "Unknown",
            &summary.unknown.to_string(),
        ),
        Line::from(format!("Submitted {}", summary.submitted)),
        Line::from(format!("Selected {}", summary.selected)),
        Line::from(format!("Not attempted {}", summary.not_attempted)),
        Line::from(format!("Status {}", summary.status)),
    ];
    lines.extend(manual_check_lines(summary));
    lines.extend(artifact_lines(summary));
    lines
}

fn artifact_lines(summary: &ImportSummaryView) -> Vec<Line<'static>> {
    if summary.artifact_paths.is_empty() {
        return Vec::new();
    }
    let mut lines = vec![Line::from(""), Line::from("Current run artifacts:")];
    lines.extend(
        summary
            .artifact_paths
            .iter()
            .map(|path| Line::from(format!("  {path}"))),
    );
    lines
}

fn manual_check_lines(summary: &ImportSummaryView) -> Vec<Line<'static>> {
    const SHOWN: usize = 20;
    if summary.needs_manual_check.is_empty() {
        return Vec::new();
    }
    let mut plus = summary
        .needs_manual_check
        .iter()
        .take(SHOWN)
        .map(|plu| format!("PLU {plu}"))
        .collect::<Vec<_>>()
        .join(", ");
    if summary.needs_manual_check.len() > SHOWN {
        plus.push_str(&format!(
            " and {} more (see logs.txt)",
            summary.needs_manual_check.len() - SHOWN
        ));
    }
    vec![
        Line::from(""),
        Line::from("Check in DIGIweb (not resent on resume):"),
        Line::from(plus),
    ]
}

fn render_details_body(app: &TerminalApp, width: u16) -> Vec<Line<'static>> {
    match app.details_context {
        DetailsContext::Analysis => render_analysis_details(app),
        DetailsContext::Readiness => render_readiness_details(app, width),
        DetailsContext::Diagnostics => render_diagnostics_details(app),
        DetailsContext::DryRun => render_dry_run_details(app),
        DetailsContext::SingleImport => render_import_details(app, true),
        DetailsContext::FullImport => render_import_details(app, false),
        DetailsContext::None => vec![Line::from("No additional details available.")],
    }
}

fn render_analysis_details(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(summary) = &app.analysis else {
        return vec![Line::from("No analysis result is available.")];
    };
    let mut lines = vec![
        heading_line("Analysis Details"),
        Line::from(""),
        Line::from(format!("Warnings: {}", summary.warning_count)),
        Line::from(format!("Blocking: {}", summary.blocking_count)),
    ];
    for message in &summary.blocking_messages {
        lines.push(Line::from(format!("BLOCKING: {message}")));
    }
    for message in &summary.warning_messages {
        lines.push(Line::from(format!("WARNING: {message}")));
    }
    if !summary.artifact_paths.is_empty() {
        lines.push(Line::from(""));
        lines.push(Line::from("Complete reports:"));
        lines.extend(
            summary
                .artifact_paths
                .iter()
                .map(|path| Line::from(format!("  {path}"))),
        );
    }
    lines
}

fn render_readiness_details(app: &TerminalApp, width: u16) -> Vec<Line<'static>> {
    let Some(summary) = &app.readiness else {
        return vec![Line::from("No readiness check has been run.")];
    };
    let mut lines = vec![
        heading_line("Readiness Details"),
        Line::from(""),
        Line::from(format!("Status: {}", summary.readiness.as_str())),
        Line::from(""),
        heading_line("Authentication:"),
        status_value_line(summary.authentication.as_str()),
    ];
    if let Some(error) = &summary.authentication_error {
        lines.push(Line::from(""));
        lines.push(heading_line("Reason:"));
        lines.push(Line::from(error.clone()));
    }
    lines.push(Line::from(""));
    lines.push(heading_line("Stores:"));
    if let Some(error) = &summary.store_error {
        lines.push(Line::from(format!("ERROR {error}")));
    } else {
        lines.extend(
            summary
                .available_stores
                .iter()
                .map(|store| Line::from(store.label())),
        );
    }
    if let Ok(config) = AppConfig::load(Path::new("config.toml")) {
        lines.extend([
            Line::from(""),
            heading_line("Host:"),
            value_line(host_from_base_url(&config.digiweb.base_url)),
            Line::from(""),
            heading_line("Client ID:"),
            value_line(config.digiweb.client_id.clone()),
        ]);
    } else {
        lines.extend([Line::from(""), Line::from("Configuration is unavailable.")]);
    }
    if summary.unverified_references > 0 {
        lines.push(Line::from(""));
        lines.push(heading_line("Missing references:"));
        lines.extend(reference_lines_from_analysis(app, width));
    }
    lines.push(Line::from(""));
    lines.push(Line::from("No PLUs were submitted."));
    lines
}

fn render_diagnostics_details(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(summary) = &app.diagnostics else {
        return vec![Line::from("No diagnostics have been run.")];
    };
    vec![
        heading_line("Diagnostics Details"),
        Line::from(""),
        Line::from(format!(
            "Missing PLU name:      {}",
            summary.missing_name_count
        )),
        Line::from(format!(
            "Duplicate barcode:    {}",
            summary.duplicate_barcode_count
        )),
        Line::from(format!("Excluded:             {}", summary.excluded)),
        Line::from(format!("Problem PLUs:         {}", summary.problem_count)),
        Line::from(""),
        Line::from("Examples are bounded in diagnostics output when available."),
    ]
}

fn render_dry_run_details(app: &TerminalApp) -> Vec<Line<'static>> {
    let Some(summary) = &app.dry_run else {
        return vec![Line::from("No dry run result is available.")];
    };
    let plu = summary
        .selected_plu
        .map(|plu| plu.to_string())
        .unwrap_or_else(|| "selected set".to_string());
    vec![
        heading_line("Dry-run Details"),
        Line::from(""),
        Line::from(format!("PLU {plu}")),
        Line::from(""),
        Line::from("Status:"),
        status_value_line(if summary.success { "VALID" } else { "EXCLUDED" }),
        Line::from(""),
        Line::from("No API writes performed."),
    ]
}

pub(super) fn render_import_details(app: &TerminalApp, single: bool) -> Vec<Line<'static>> {
    let Some(summary) = &app.import_result else {
        return vec![Line::from("No import result is available.")];
    };
    let mut lines = vec![
        heading_line(if single {
            "Single Import Details"
        } else {
            "Full Import Details"
        }),
        Line::from(""),
    ];
    if single && let Some(plu) = summary.selected_plu {
        lines.push(Line::from(format!("PLU: {plu}")));
        lines.push(Line::from(""));
    }
    lines.extend([
        Line::from(format!("Selected:   {}", summary.selected)),
        Line::from(format!("Submitted:  {}", summary.submitted)),
        Line::from(format!("Successful: {}", summary.succeeded)),
        Line::from(format!("Failed:     {}", summary.failed)),
        Line::from(format!("Unknown:    {}", summary.unknown)),
        Line::from(format!("Not attempted: {}", summary.not_attempted)),
        Line::from(""),
        Line::from("Status:"),
        status_value_line(&summary.status),
    ]);
    if !summary.failures.is_empty() {
        lines.push(Line::from(""));
        lines.push(heading_line("Failed PLUs:"));
        for failure in &summary.failures {
            lines.extend([
                Line::from(""),
                Line::from(format!("PLU {}", failure.plu_number)),
                Line::from(format!("Status: {}", failure.status)),
                Line::from(format!("Stage: {}", failure.stage)),
                Line::from("Reason:"),
                Line::from(failure.reason.clone()),
            ]);
        }
        if summary.failures.len() < summary.failed + summary.unknown {
            lines.push(Line::from(""));
            lines.push(Line::from(format!(
                "Showing {} of {} failed or unknown records.",
                summary.failures.len(),
                summary.failed + summary.unknown
            )));
        }
    }
    if summary.not_attempted > 0 && !summary.continue_on_error {
        lines.push(Line::from(""));
        lines.push(Line::from("Import stopped because:"));
        lines.push(Line::from("Stop at first PLU error was enabled."));
    }
    lines
}

fn format_progress_duration(duration: Duration) -> String {
    let total = duration.as_secs();
    let hours = total / 3600;
    let minutes = (total % 3600) / 60;
    let seconds = total % 60;
    if hours > 0 {
        format!("{hours:02}:{minutes:02}:{seconds:02}")
    } else {
        format!("{minutes:02}:{seconds:02}")
    }
}

fn body_area(area: Rect) -> Rect {
    Rect {
        x: area.x + 2,
        y: area.y + 3,
        width: area.width.saturating_sub(4),
        height: 1,
    }
}

fn render_menu(frame: &mut ratatui::Frame<'_>, area: Rect, app: &TerminalApp) {
    let items = app
        .menu_items()
        .into_iter()
        .enumerate()
        .map(|(index, item)| {
            let prefix = if index == app.selected_index {
                "> "
            } else {
                "  "
            };
            let style = if index == app.selected_index {
                selected_style()
            } else {
                Style::default()
            };
            ListItem::new(Line::from(format!("{prefix}{item}"))).style(style)
        })
        .collect::<Vec<_>>();
    frame.render_widget(
        List::new(items).block(Block::default().borders(Borders::ALL).title("Actions")),
        area,
    );
}

pub(super) fn status_line(ok: bool, label: &str, value: &str) -> Line<'static> {
    let symbol = if ok { "OK" } else { "WARN" };
    let status_style = if ok {
        success_style()
    } else if matches!(
        value.to_ascii_uppercase().as_str(),
        "MISSING" | "FAILED" | "FAIL" | "NOT READY"
    ) {
        error_style()
    } else {
        warning_style()
    };
    Line::from(vec![
        Span::styled(symbol.to_string(), status_style),
        Span::raw(" "),
        Span::styled(format!("{label:<24}"), heading_style()),
        Span::styled(value.to_string(), value_style()),
    ])
}

fn selected_style() -> Style {
    Style::default()
        .fg(Color::Cyan)
        .add_modifier(Modifier::BOLD)
}

fn success_style() -> Style {
    color_style(Color::Green)
}

fn warning_style() -> Style {
    color_style(Color::Yellow)
}

fn error_style() -> Style {
    color_style(Color::Red)
}

fn heading_style() -> Style {
    color_style(Color::Cyan)
}

fn value_style() -> Style {
    color_style(Color::White)
}

fn color_style(color: Color) -> Style {
    if std::env::var_os("NO_COLOR").is_some() {
        Style::default()
    } else {
        Style::default().fg(color)
    }
}

fn secondary_style() -> Style {
    color_style(Color::Gray)
}

fn heading_line(text: impl Into<String>) -> Line<'static> {
    Line::from(Span::styled(text.into(), heading_style()))
}

fn value_line(text: impl Into<String>) -> Line<'static> {
    Line::from(Span::styled(text.into(), value_style()))
}

fn status_value_line(value: &str) -> Line<'static> {
    let upper = value.to_ascii_uppercase();
    let style = if upper.contains("FAILED") || upper.contains("FAIL") || upper.contains("NOT READY")
    {
        error_style()
    } else if upper.contains("OK")
        || upper.contains("READY")
        || upper.contains("SUCCESS")
        || upper.contains("PASSED")
        || upper.contains("CONFIGURED")
    {
        success_style()
    } else if upper.contains("WARN") || upper.contains("UNKNOWN") || upper.contains("REVIEW") {
        warning_style()
    } else {
        value_style()
    };
    Line::from(Span::styled(value.to_string(), style))
}

pub fn logo_lines(mode: LogoMode) -> Vec<String> {
    match mode {
        LogoMode::Full => vec![
            "████    ███   ██████   ███".to_string(),
            "██ ██    ██  ██        ██".to_string(),
            "██  ██   ██  ██  ███   ██".to_string(),
            "██ ██    ██  ██   ██   ██".to_string(),
            "████    ███   ██████   ███".to_string(),
            format!(
                "DIGIweb PLU Importer · to-digi-rs v{}",
                env!("CARGO_PKG_VERSION")
            ),
        ],
        LogoMode::Compact => vec![format!("DIGI · to-digi-rs v{}", env!("CARGO_PKG_VERSION"))],
    }
}

fn configured_target() -> String {
    AppConfig::load(Path::new("config.toml"))
        .map(|config| host_from_base_url(&config.digiweb.base_url))
        .unwrap_or_else(|_| "unavailable (check config.toml)".to_string())
}

pub fn reference_lines(
    departments: &[u32],
    groups: &[(u32, u32)],
    label_formats: &[u32],
    width: u16,
) -> Vec<Line<'static>> {
    compact_references(departments, groups, label_formats, width)
        .lines()
        .map(|line| {
            if line == "Groups:"
                || line.starts_with("Departments:")
                || line.starts_with("Label formats:")
            {
                heading_line(line.to_string())
            } else {
                value_line(line.to_string())
            }
        })
        .collect()
}

pub fn compact_references(
    departments: &[u32],
    groups: &[(u32, u32)],
    label_formats: &[u32],
    width: u16,
) -> String {
    let departments = sorted_unique(departments);
    let label_formats = sorted_unique(label_formats);
    let mut group_map: BTreeMap<u32, BTreeSet<u32>> = BTreeMap::new();
    for (department, group) in groups {
        group_map.entry(*department).or_default().insert(*group);
    }

    let mut lines = Vec::new();
    lines.push(format!("Departments: {}", join_u32s(&departments)));
    lines.push(String::new());
    lines.push("Groups:".to_string());
    for (department, values) in group_map {
        let values = values.into_iter().collect::<Vec<_>>();
        let prefix = format!("  Department {department:02}: ");
        push_wrapped_line(&mut lines, &prefix, &join_u32s(&values), width);
    }
    lines.push(String::new());
    lines.push(format!("Label formats: {}", join_u32s(&label_formats)));
    lines.join("\n")
}

fn sorted_unique(values: &[u32]) -> Vec<u32> {
    values
        .iter()
        .copied()
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect()
}

fn join_u32s(values: &[u32]) -> String {
    if values.is_empty() {
        "none".to_string()
    } else {
        values
            .iter()
            .map(u32::to_string)
            .collect::<Vec<_>>()
            .join(", ")
    }
}

fn push_wrapped_line(lines: &mut Vec<String>, prefix: &str, value: &str, width: u16) {
    let width = usize::from(width.max(32));
    if prefix.len() + value.len() <= width {
        lines.push(format!("{prefix}{value}"));
        return;
    }

    let indent = " ".repeat(prefix.len());
    let mut current = prefix.to_string();
    for part in value.split(", ") {
        let separator = if current.trim_end().ends_with(':') {
            ""
        } else {
            ", "
        };
        if current.len() + separator.len() + part.len() > width && current != prefix {
            lines.push(current);
            current = format!("{indent}{part}");
        } else {
            current.push_str(separator);
            current.push_str(part);
        }
    }
    lines.push(current);
}

fn footer_text(app: &TerminalApp) -> &'static str {
    if app.input_mode.is_some() {
        return match app.input_mode {
            Some(InputMode::DryRunPlu | InputMode::LivePlu) => "Enter run    Esc cancel",
            Some(InputMode::BarcodeExample) => "Enter preview    Esc cancel",
            _ => "Enter save    Esc cancel",
        };
    }
    if app.screen == Screen::Main {
        return "Up/Down move    Enter select";
    }
    match app.screen {
        Screen::Details => "Up/Down scroll    Esc back",
        Screen::FullImportProgress => "Import running",
        _ => "Up/Down move    Enter select    Esc back",
    }
}
