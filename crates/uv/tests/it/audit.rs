//! Tests for the audit commands, which are never allowed in this build.

use wiremock::MockServer;

use uv_test::uv_snapshot;

/// `uv audit` refuses before reading the project, whatever vulnerability service is configured, and
/// the service receives no requests. The refusal takes precedence over the check for offline mode.
#[tokio::test]
async fn audit_not_allowed() {
    let context = uv_test::test_context!("3.12");

    let server = MockServer::start().await;

    uv_snapshot!(context.filters(), context
        .audit()
        .arg("--service-url")
        .arg(server.uri()), @"
    exit_code: 2 (failure)
    ----- stderr -----
    error: Auditing is not allowed in this build
    ");

    uv_snapshot!(context.filters(), context.audit().arg("--offline"), @"
    exit_code: 2 (failure)
    ----- stderr -----
    error: Auditing is not allowed in this build
    ");

    let requests = server.received_requests().await;
    assert!(requests.is_some_and(|requests| requests.is_empty()));
}

/// `uv tool audit` refuses before reading the installed tools, whatever vulnerability service is
/// configured, and the service receives no requests.
#[tokio::test]
async fn tool_audit_not_allowed() {
    let context = uv_test::test_context!("3.12").with_tool_dirs();

    let server = MockServer::start().await;

    uv_snapshot!(context.filters(), context
        .tool_audit()
        .arg("--all")
        .arg("--service-url")
        .arg(server.uri()), @"
    exit_code: 2 (failure)
    ----- stderr -----
    error: Auditing is not allowed in this build
    ");

    let requests = server.received_requests().await;
    assert!(requests.is_some_and(|requests| requests.is_empty()));
}
