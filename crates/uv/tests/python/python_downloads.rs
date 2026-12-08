use anyhow::Result;
use assert_fs::prelude::*;
use indoc::indoc;
use uv_static::EnvVars;
use uv_test::uv_snapshot;

/// Python downloads are never allowed in this build: `uv python install` refuses even when the
/// user opts in with an environment variable, a flag, or configuration.
#[test]
fn python_install_downloads_never_allowed() -> Result<()> {
    // The context opts into downloads with `UV_PYTHON_DOWNLOADS=automatic`, to no effect
    let context = uv_test::test_context_with_versions!(&[])
        .with_managed_python_dirs()
        .with_filtered_python_sources();

    uv_snapshot!(context.filters(), context.python_install().arg("3.12"), @r#"
    exit_code: 1 (failure)
    ----- stderr -----
    Python downloads are not allowed (`python-downloads = "never"`). Change to `python-downloads = "manual"` to allow explicit installs.
    "#);

    // An explicit flag doesn't enable them either
    uv_snapshot!(context.filters(), context.python_install().arg("3.12").arg("--allow-python-downloads"), @r#"
    exit_code: 1 (failure)
    ----- stderr -----
    Python downloads are not allowed (`python-downloads = "never"`). Change to `python-downloads = "manual"` to allow explicit installs.
    "#);

    // Nor does configuration
    context.temp_dir.child("uv.toml").write_str(indoc! {r#"
        python-downloads = "automatic"
    "#})?;
    uv_snapshot!(context.filters(), context.python_install().arg("3.12").env_remove(EnvVars::UV_PYTHON_DOWNLOADS), @r#"
    exit_code: 1 (failure)
    ----- stderr -----
    Python downloads are not allowed (`python-downloads = "never"`). Change to `python-downloads = "manual"` to allow explicit installs.
    "#);

    Ok(())
}

/// Python downloads are never allowed in this build: interpreter discovery fails instead of
/// downloading, even when the user opts in with an environment variable or a flag.
#[test]
fn venv_python_downloads_never_allowed() {
    // The context opts into downloads with `UV_PYTHON_DOWNLOADS=automatic`, to no effect
    let context = uv_test::test_context_with_versions!(&[])
        .with_managed_python_dirs()
        .with_filtered_python_sources();

    uv_snapshot!(context.filters(), context.venv().arg("--python").arg("3.12"), @"
    exit_code: 2 (failure)
    ----- stderr -----
    error: No interpreter found for Python 3.12 in [PYTHON SOURCES]

    hint: A managed Python download is available for Python 3.12, but Python downloads are set to 'never'
    ");

    // An explicit flag doesn't enable them either
    uv_snapshot!(context.filters(), context.venv().arg("--python").arg("3.12").arg("--allow-python-downloads"), @"
    exit_code: 2 (failure)
    ----- stderr -----
    error: No interpreter found for Python 3.12 in [PYTHON SOURCES]

    hint: A managed Python download is available for Python 3.12, but Python downloads are set to 'never'
    ");

    context.venv.assert(predicates::path::missing());
}
