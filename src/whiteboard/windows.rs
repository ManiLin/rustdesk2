use super::{
    server::{Ripple, EVENT_PROXY},
    win_linux::{create_font_face, draw_text},
    Cursor, CustomEvent,
};
use hbb_common::{anyhow::anyhow, log, ResultType};
use softbuffer::{Context, Surface};
use std::{
    collections::HashMap,
    num::NonZeroU32,
    sync::Arc,
    time::{Duration, Instant},
};
use tao::{
    dpi::{PhysicalPosition, PhysicalSize},
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder},
    platform::windows::{WindowBuilderExtWindows, WindowExtWindows},
    window::WindowBuilder,
};
use tiny_skia::{Color, FillRule, Paint, PathBuilder, PixmapMut, Stroke, Transform};
use winapi::{
    shared::windef::HWND,
    um::winuser::{
        SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOOWNERZORDER, SWP_NOSIZE,
    },
};

/// How often the overlay re-asserts its topmost position.
const TOPMOST_INTERVAL: Duration = Duration::from_millis(400);
const TEMPORARY_CURSOR_TIMEOUT: Duration = Duration::from_secs(1);

struct VisibleCursor {
    cursor: Cursor,
    expires_at: Option<Instant>,
}

impl VisibleCursor {
    fn new(cursor: Cursor, now: Instant) -> Self {
        let expires_at = cursor.temporary.then(|| now + TEMPORARY_CURSOR_TIMEOUT);
        Self { cursor, expires_at }
    }

    fn is_visible(&self, now: Instant) -> bool {
        self.expires_at.map_or(true, |deadline| now < deadline)
    }
}

pub(super) fn create_event_loop() -> ResultType<()> {
    let face = match create_font_face() {
        Ok(face) => Some(face),
        Err(err) => {
            log::error!("Failed to create font face: {}", err);
            None
        }
    };

    let event_loop = EventLoopBuilder::<(String, CustomEvent)>::with_user_event().build();
    let mut window_builder = WindowBuilder::new()
        .with_title("RustDesk whiteboard")
        .with_transparent(true)
        .with_always_on_top(true)
        .with_skip_taskbar(true)
        .with_decorations(false);

    let mut final_size = None;
    if let Ok((x, y, w, h)) = super::server::get_displays_rect() {
        if w > 0 && h > 0 {
            final_size = Some(PhysicalSize::new(w, h));
            window_builder = window_builder
                .with_position(PhysicalPosition::new(x, y))
                .with_inner_size(PhysicalSize::new(1, 1));
        } else {
            window_builder =
                window_builder.with_fullscreen(Some(tao::window::Fullscreen::Borderless(None)));
        }
    } else {
        window_builder =
            window_builder.with_fullscreen(Some(tao::window::Fullscreen::Borderless(None)));
    }

    let window = Arc::new(window_builder.build::<(String, CustomEvent)>(&event_loop)?);
    window.set_ignore_cursor_events(true)?;

    let context = Context::new(window.clone()).map_err(|e| {
        log::error!("Failed to create context: {}", e);
        anyhow!(e.to_string())
    })?;
    let mut surface = Surface::new(&context, window.clone()).map_err(|e| {
        log::error!("Failed to create surface: {}", e);
        anyhow!(e.to_string())
    })?;

    let proxy = event_loop.create_proxy();
    EVENT_PROXY.write().unwrap().replace(proxy);
    let _call_on_ret = crate::common::SimpleCallOnReturn {
        b: true,
        f: Box::new(move || {
            let _ = EVENT_PROXY.write().unwrap().take();
        }),
    };

    let hwnd: HWND = window.hwnd() as _;
    let mut last_topmost = Instant::now();
    let mut ripples: Vec<Ripple> = Vec::new();
    let mut last_cursors: HashMap<String, VisibleCursor> = HashMap::new();
    let mut resized = final_size.is_none();

    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Poll;

        match event {
            Event::WindowEvent { event, .. } => match event {
                WindowEvent::CloseRequested => {
                    *control_flow = ControlFlow::Exit;
                }
                _ => {}
            },
            Event::RedrawRequested(_) => {
                if !resized {
                    if let Some(size) = final_size.take() {
                        window.set_inner_size(size);
                    }
                    resized = true;
                    return;
                }

                let (width, height) = {
                    let size = window.inner_size();
                    (size.width, size.height)
                };

                let (Some(width), Some(height)) = (NonZeroU32::new(width), NonZeroU32::new(height))
                else {
                    return;
                };
                if let Err(e) = surface.resize(width, height) {
                    log::error!("Failed to resize surface: {}", e);
                    return;
                }

                let mut buffer = match surface.buffer_mut() {
                    Ok(buf) => buf,
                    Err(e) => {
                        log::error!("Failed to get buffer: {}", e);
                        return;
                    }
                };
                let Some(mut pixmap) = PixmapMut::from_bytes(
                    bytemuck::cast_slice_mut(&mut buffer),
                    width.get(),
                    height.get(),
                ) else {
                    log::error!("Failed to create pixmap from buffer");
                    return;
                };
                pixmap.fill(Color::TRANSPARENT);

                Ripple::retain_active(&mut ripples);
                for ripple in &ripples {
                    let (radius, alpha) = ripple.get_radius_alpha();

                    let mut ripple_paint = Paint::default();
                    // Note: The real color is bgra here.
                    let rgba = super::argb_to_rgba(ripple.argb);
                    ripple_paint.set_color_rgba8(rgba.2, rgba.1, rgba.0, (alpha * 128.0) as u8);
                    ripple_paint.anti_alias = true;

                    let mut ripple_pb = PathBuilder::new();
                    ripple_pb.push_circle(ripple.x, ripple.y, radius);
                    if let Some(path) = ripple_pb.finish() {
                        pixmap.fill_path(
                            &path,
                            &ripple_paint,
                            FillRule::Winding,
                            Transform::identity(),
                            None,
                        );
                    }
                }

                let now = Instant::now();
                last_cursors.retain(|_, cursor| cursor.is_visible(now));
                for VisibleCursor { cursor, .. } in last_cursors.values() {
                    let (x, y) = (cursor.x, cursor.y);
                    let size = 1.1f32;

                    let mut pb = PathBuilder::new();
                    pb.move_to(x, y);
                    pb.line_to(x, y + 16.0 * size);
                    pb.line_to(x + 4.0 * size, y + 13.0 * size);
                    pb.line_to(x + 7.0 * size, y + 20.0 * size);
                    pb.line_to(x + 9.0 * size, y + 19.0 * size);
                    pb.line_to(x + 6.0 * size, y + 12.0 * size);
                    pb.line_to(x + 11.0 * size, y + 12.0 * size);
                    pb.close();

                    if let Some(path) = pb.finish() {
                        let rgba = super::argb_to_rgba(cursor.argb);
                        let mut shadow_paint = Paint::default();
                        shadow_paint.set_color_rgba8(0, 0, 0, 70);
                        shadow_paint.anti_alias = true;
                        pixmap.fill_path(
                            &path,
                            &shadow_paint,
                            FillRule::Winding,
                            Transform::from_translate(1.0, 2.0),
                            None,
                        );
                        let mut arrow_paint = Paint::default();
                        // Note: The real color is bgra here.
                        arrow_paint.set_color_rgba8(rgba.2, rgba.1, rgba.0, rgba.3);
                        arrow_paint.anti_alias = true;
                        pixmap.fill_path(
                            &path,
                            &arrow_paint,
                            FillRule::Winding,
                            Transform::identity(),
                            None,
                        );

                        let mut outline_paint = Paint::default();
                        outline_paint.set_color_rgba8(255, 255, 255, 255);
                        outline_paint.anti_alias = true;
                        let mut stroke = Stroke::default();
                        stroke.width = 1.5f32;
                        pixmap.stroke_path(
                            &path,
                            &outline_paint,
                            &stroke,
                            Transform::identity(),
                            None,
                        );

                        face.as_ref().map(|face| {
                            draw_text(
                                &mut pixmap,
                                face,
                                &cursor.text,
                                x + 19.0 * size,
                                y + 30.0 * size,
                                &arrow_paint,
                                13.0f32,
                                super::server::is_light_argb(cursor.argb),
                            );
                        });
                    }
                }

                if let Err(e) = buffer.present() {
                    log::error!("Failed to present surface: {}", e);
                    return;
                }
            }
            Event::MainEventsCleared => {
                // Other topmost windows (the incoming connection window, the
                // taskbar, ...) get above us when activated; keep the remote
                // cursors on top of everything.
                if last_topmost.elapsed() >= TOPMOST_INTERVAL {
                    unsafe {
                        SetWindowPos(
                            hwnd,
                            HWND_TOPMOST,
                            0,
                            0,
                            0,
                            0,
                            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER,
                        );
                    }
                    last_topmost = Instant::now();
                }
                window.request_redraw();
            }
            Event::UserEvent((k, evt)) => match evt {
                CustomEvent::Cursor(cursor) => {
                    if cursor.btns != 0 {
                        ripples.push(Ripple {
                            x: cursor.x,
                            y: cursor.y,
                            argb: cursor.argb,
                            start_time: Instant::now(),
                        });
                    }
                    last_cursors.insert(k, VisibleCursor::new(cursor, Instant::now()));
                }
                CustomEvent::Clear => {
                    last_cursors.remove(&k);
                }
                CustomEvent::Exit => {
                    *control_flow = ControlFlow::Exit;
                }
            },
            _ => (),
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cursor(temporary: bool) -> Cursor {
        Cursor {
            x: 10.0,
            y: 20.0,
            argb: 0xff0000ff,
            btns: 0,
            text: String::new(),
            temporary,
        }
    }

    #[test]
    fn temporary_cursor_expires_one_second_after_its_latest_update() {
        let start = Instant::now();
        let mut displayed = VisibleCursor::new(cursor(true), start);
        assert!(displayed.is_visible(start + Duration::from_millis(999)));
        assert!(!displayed.is_visible(start + Duration::from_secs(1)));

        let update = start + Duration::from_millis(500);
        displayed = VisibleCursor::new(cursor(true), update);
        assert!(displayed.is_visible(start + Duration::from_secs(1)));
        assert!(!displayed.is_visible(update + Duration::from_secs(1)));
    }

    #[test]
    fn explicitly_shared_cursor_has_no_idle_deadline() {
        let start = Instant::now();
        let displayed = VisibleCursor::new(cursor(false), start);
        assert!(displayed.is_visible(start + Duration::from_secs(60)));
    }
}
