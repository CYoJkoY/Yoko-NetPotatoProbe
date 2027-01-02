const { spawn } = require('child_process')

const marker = 'NetPotatoProbe: wrapper fixture complete'
const mode = process.env.NETPOTATO_WRAPPER_FIXTURE_MODE

if (mode === 'wrapper_fixture_success') {
    console.log(marker)
    console.error('NetPotatoProbe: wrapper fixture stderr complete')
} else if (mode === 'wrapper_fixture_nonzero') {
    console.log(marker)
    process.exitCode = 7
} else if (mode === 'wrapper_fixture_missing_marker') {
    console.log(marker.toUpperCase())
    console.log(`${marker} is not an exact marker`)
} else if (mode === 'wrapper_fixture_script_error') {
    console.log(marker)
    console.error('SCRIPT ERROR: Assertion failed.')
} else if (mode === 'wrapper_fixture_overflow') {
    console.log(marker)
    process.stdout.write('x'.repeat(300000))
} else if (mode === 'wrapper_fixture_timeout' || mode === 'wrapper_fixture_orphan') {
    console.log(marker)
    const descendant = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'inherit' })
    console.log(`NetPotatoProbe: wrapper descendant pid ${descendant.pid}`)
    if (mode === 'wrapper_fixture_orphan') process.exit(0)
    setInterval(() => {}, 1000)
} else {
    console.error(`Unknown wrapper fixture mode: ${mode}`)
    process.exitCode = 2
}
