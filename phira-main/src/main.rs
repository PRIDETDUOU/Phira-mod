fn main() {
    eprintln!("PROBE main enter");
    // Deeplink support
    for arg in std::env::args().skip(1) {
        let arg = arg.trim().to_owned();
        if arg.contains("://") {
            phira::deeplink::set_deeplink(arg);
            break;
        }
    }
    eprintln!("PROBE before quad_main");
    phira::quad_main();
    eprintln!("PROBE after quad_main");
}
