use native_windows_gui as nwg;
use nwg::{Bitmap, Event, GridLayoutItem};
use std::cell::Cell;
use std::rc::Rc;

const GIF_DATA: &[u8] = include_bytes!("./res/spin.gif");
const LABEL_DATA: &[u8] = include_bytes!("./res/label.png");
const GIF_SIZE: i32 = 32;
const BG_COLOR: [u8; 3] = [90, 90, 120];
const BORDER_COLOR: [u8; 3] = [40, 40, 40];
const GIF_DELAY: u64 = 30;

#[derive(Default)]
struct BasicApp {
    window: nwg::Window,

    border_image: nwg::ImageFrame,
    bg_image: nwg::ImageFrame,
    gif_image: nwg::ImageFrame,
    label_image: nwg::ImageFrame,

    border_layout: nwg::GridLayout,
    bg_layout: nwg::GridLayout,
    inner_layout: nwg::GridLayout,

    timer: nwg::AnimationTimer,
    decoder: nwg::ImageDecoder,
    gif_index: Cell<usize>,
    gif_images: Vec<Bitmap>,
}

impl BasicApp {
    fn exit(&self) {
        self.timer.stop();
        nwg::stop_thread_dispatch();
    }

    fn load_gif(&mut self) -> Result<(), nwg::NwgError> {
        let image_source = self.decoder.from_stream(GIF_DATA)?;
        for frame_index in 0..image_source.frame_count() {
            let image_data = image_source.frame(frame_index)?;
            let image_data = self
                .decoder
                .resize_image(&image_data, [GIF_SIZE as u32, GIF_SIZE as u32])?;
            let bmp = image_data.as_bitmap()?;
            self.gif_images.push(bmp);
        }
        Ok(())
    }

    fn update_gif(&self) -> Result<(), nwg::NwgError> {
        let images = &self.gif_images;
        if images.is_empty() {
            return Err(nwg::NwgError::ImageDecoderError(
                -1,
                "no gif images".to_string(),
            ));
        }
        let image_index = self.gif_index.get();
        self.gif_image.set_bitmap(Some(&images[image_index]));
        self.gif_index.set((image_index + 1) % images.len());
        Ok(())
    }

    fn build() -> Result<Self, nwg::NwgError> {
        let mut ui = Self {
            decoder: nwg::ImageDecoder::new()?,
            ..Default::default()
        };
        let col_cnt: i32 = 7;
        let row_cnt: i32 = 3;
        let border_width: i32 = 1;
        let window_size = (
            GIF_SIZE * col_cnt + 2 * border_width,
            GIF_SIZE * row_cnt + 2 * border_width,
        );

        // Controls
        nwg::Window::builder()
            .flags(nwg::WindowFlags::POPUP | nwg::WindowFlags::VISIBLE)
            .size(window_size)
            .center(true)
            .build(&mut ui.window)?;

        nwg::ImageFrame::builder()
            .parent(&ui.window)
            .size(window_size)
            .background_color(Some(BORDER_COLOR))
            .build(&mut ui.border_image)?;

        nwg::ImageFrame::builder()
            .parent(&ui.border_image)
            .size((row_cnt * GIF_SIZE, col_cnt * GIF_SIZE))
            .background_color(Some(BG_COLOR))
            .build(&mut ui.bg_image)?;

        nwg::ImageFrame::builder()
            .parent(&ui.bg_image)
            .size((GIF_SIZE, GIF_SIZE))
            .background_color(Some(BG_COLOR))
            .build(&mut ui.gif_image)?;

        nwg::ImageFrame::builder()
            .parent(&ui.bg_image)
            .background_color(Some(BG_COLOR))
            .bitmap(Some(&Bitmap::from_bin(LABEL_DATA)?))
            .build(&mut ui.label_image)?;

        nwg::AnimationTimer::builder()
            .parent(&ui.window)
            .interval(std::time::Duration::from_millis(GIF_DELAY))
            .build(&mut ui.timer)?;

        // Layouts
        nwg::GridLayout::builder()
            .parent(&ui.window)
            .spacing(0)
            .margin([0, 0, 0, 0])
            .max_column(Some(1))
            .max_row(Some(1))
            .child_item(GridLayoutItem::new(&ui.border_image, 0, 0, 1, 1))
            .build(&ui.border_layout)?;

        nwg::GridLayout::builder()
            .parent(&ui.border_image)
            .spacing(0)
            .margin([
                border_width as _,
                border_width as _,
                border_width as _,
                border_width as _,
            ])
            .max_column(Some(1))
            .max_row(Some(1))
            .child_item(GridLayoutItem::new(&ui.bg_image, 0, 0, 1, 1))
            .build(&ui.bg_layout)?;

        nwg::GridLayout::builder()
            .parent(&ui.bg_image)
            .spacing(0)
            .margin([0, 0, 0, 0])
            .max_column(Some(col_cnt as _))
            .max_row(Some(row_cnt as _))
            .child_item(GridLayoutItem::new(&ui.gif_image, 2, 1, 1, 1))
            .child_item(GridLayoutItem::new(&ui.label_image, 3, 1, 3, 1))
            .build(&ui.inner_layout)?;

        ui.load_gif()?;
        Ok(ui)
    }

    fn run() -> Result<(), nwg::NwgError> {
        nwg::init()?;
        let app = Rc::new(Self::build()?);
        let target = Rc::downgrade(&app);
        let _events = EventBinding(nwg::full_bind_event_handler(
            &app.window.handle,
            move |event, _, _| {
                let Some(app) = target.upgrade() else {
                    return;
                };
                match event {
                    Event::OnWindowClose => app.exit(),
                    Event::OnTimerTick => {
                        if let Err(e) = app.update_gif() {
                            eprintln!("{:?}", e);
                        }
                    }
                    _ => {}
                }
            },
        ));
        app.timer.start();
        nwg::dispatch_thread_events();
        Ok(())
    }
}

// Unbind before the window and its controls are destroyed, including on unwind.
struct EventBinding(nwg::EventHandler);

impl Drop for EventBinding {
    fn drop(&mut self) {
        nwg::unbind_event_handler(&self.0);
    }
}

pub fn setup() {
    std::thread::spawn(move || {
        if let Err(e) = BasicApp::run() {
            eprintln!("{:?}", e);
        }
    });
}
