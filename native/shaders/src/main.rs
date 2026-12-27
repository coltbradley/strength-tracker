//! `shaders <scene.wgsl>` prints it as Metal. Binding n of the source is
//! texture, sampler or buffer n in Metal; vertex data comes in by attribute.

use naga::back::msl;

fn main() {
    let path = std::env::args().nth(1).expect("shaders <scene.wgsl>");
    let source = std::fs::read_to_string(&path).expect("no source");
    let module = naga::front::wgsl::parse_str(&source).unwrap_or_else(|e| panic!("{}", e.emit_to_string(&source)));
    let info = naga::valid::Validator::new(naga::valid::ValidationFlags::all(), naga::valid::Capabilities::empty())
        .validate(&module)
        .unwrap_or_else(|e| panic!("{}", e.emit_to_string(&source)));

    let mut resources = msl::EntryPointResources::default();
    for (_, global) in module.global_variables.iter() {
        let Some(binding) = global.binding else { continue };
        let slot = binding.binding as u8;
        let mut target = msl::BindTarget::default();
        match module.types[global.ty].inner {
            naga::TypeInner::Image { .. } => target.texture = Some(slot),
            naga::TypeInner::Sampler { .. } => target.sampler = Some(msl::BindSamplerTarget::Resource(slot)),
            _ => target.buffer = Some(slot),
        }
        resources.resources.insert(binding, target);
    }
    let options = msl::Options {
        lang_version: (2, 4),
        per_entry_point_map: module.entry_points.iter().map(|e| (e.name.clone(), resources.clone())).collect(),
        fake_missing_bindings: false,
        // Every loop here counts to a number the app sets.
        force_loop_bounding: false,
        ..Default::default()
    };
    let (metal, translated) = msl::write_string(&module, &info, &options, &msl::PipelineOptions::default()).expect("no Metal");
    for name in translated.entry_point_names { name.expect("an entry point without its bindings"); }
    print!("{metal}");
}
