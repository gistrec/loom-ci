use safer_ffi::prelude::*;
use std::sync::{Mutex, MutexGuard, PoisonError};
use windows::{
    Data::Xml::Dom::XmlDocument,
    Foundation::{IPropertyValue, TypedEventHandler},
    UI::Notifications::{NotificationSetting, ToastActivatedEventArgs, ToastNotification, ToastNotificationManager, ToastNotifier},
    core::{HRESULT, HSTRING, IInspectable, Interface, Ref, Result},
};
use windows_registry::CURRENT_USER;

const UNAVAILABLE: u32 = 0;
const ENABLED: u32 = 1;
const DISABLED: u32 = 2;
const NOTHING_SHOWN_YET: HRESULT = HRESULT::from_win32(1168);

type Activated = extern "C" fn(char_p::Raw, char_p::Raw);

#[derive(Clone)]
struct Toasts {
    app: HSTRING,
    input: HSTRING,
    notifier: ToastNotifier,
    activated: Activated,
}

static TOASTS: Mutex<Option<Toasts>> = Mutex::new(None);

fn lock() -> MutexGuard<'static, Option<Toasts>> {
    TOASTS.lock().unwrap_or_else(PoisonError::into_inner)
}

fn toasts<T>(f: impl FnOnce(Toasts) -> Result<T>) -> Option<T> {
    let toasts = lock().clone()?;
    f(toasts).ok()
}

fn key(app: &str) -> String {
    format!(r"Software\Classes\AppUserModelId\{app}")
}

fn activate(event: &IInspectable, input: &HSTRING, activated: Activated) -> Result<()> {
    let event: ToastActivatedEventArgs = event.cast()?;
    let typed = event
        .UserInput()
        .and_then(|values| values.Lookup(input))
        .and_then(|value| value.cast::<IPropertyValue>())
        .and_then(|value| value.GetString())
        .unwrap_or_default();
    if let (Ok(arguments), Ok(typed)) = (char_p::Box::try_from(event.Arguments()?.to_string()), char_p::Box::try_from(typed.to_string())) {
        activated(arguments.as_ref().into(), typed.as_ref().into());
    }
    Ok(())
}

impl Toasts {
    fn connect(app: &str, name: &str, input: &str, activated: Activated) -> Result<Self> {
        CURRENT_USER.create(key(app))?.set_string("DisplayName", name)?;
        let app = HSTRING::from(app);
        Ok(Self {
            notifier: ToastNotificationManager::CreateToastNotifierWithId(&app)?,
            input: HSTRING::from(input),
            app,
            activated,
        })
    }

    fn setting(&self) -> u32 {
        match self.notifier.Setting() {
            Ok(NotificationSetting::Enabled) => ENABLED,
            Ok(_) => DISABLED,
            Err(error) if error.code() == NOTHING_SHOWN_YET => ENABLED,
            Err(_) => UNAVAILABLE,
        }
    }

    fn show(&self, xml: &str, tag: &str, group: &str) -> Result<()> {
        let document = XmlDocument::new()?;
        document.LoadXml(&HSTRING::from(xml))?;
        let toast = ToastNotification::CreateToastNotification(&document)?;
        toast.SetTag(&HSTRING::from(tag))?;
        toast.SetGroup(&HSTRING::from(group))?;
        let (input, activated) = (self.input.clone(), self.activated);
        toast.Activated(&TypedEventHandler::new(move |_, event: Ref<IInspectable>| activate(event.ok()?, &input, activated)))?;
        self.remove(tag, group)?;
        self.notifier.Show(&toast)
    }

    fn tags(&self, group: &str) -> Result<Vec<String>> {
        let mut tags = Vec::new();
        for toast in ToastNotificationManager::History()?.GetHistoryWithId(&self.app)? {
            if toast.Group()? == group {
                tags.push(toast.Tag()?.to_string());
            }
        }
        Ok(tags)
    }

    fn remove(&self, tag: &str, group: &str) -> Result<()> {
        ToastNotificationManager::History()?.RemoveGroupedTagWithId(&HSTRING::from(tag), &HSTRING::from(group), &self.app)
    }

    fn clear(&self) -> Result<()> {
        ToastNotificationManager::History()?.ClearWithId(&self.app)
    }
}

#[ffi_export]
pub fn loom_toasts_connect(app: char_p::Ref<'_>, name: char_p::Ref<'_>, input: char_p::Ref<'_>, activated: extern "C" fn(char_p::Raw, char_p::Raw)) -> bool {
    let connected = Toasts::connect(app.to_str(), name.to_str(), input.to_str(), activated).ok();
    let available = connected.is_some();
    *lock() = connected;
    available
}

#[ffi_export]
pub fn loom_toasts_setting() -> u32 {
    toasts(|toasts| Ok(toasts.setting())).unwrap_or(UNAVAILABLE)
}

#[ffi_export]
pub fn loom_toasts_show(xml: char_p::Ref<'_>, tag: char_p::Ref<'_>, group: char_p::Ref<'_>) -> bool {
    toasts(|toasts| toasts.show(xml.to_str(), tag.to_str(), group.to_str())).is_some()
}

#[ffi_export]
pub fn loom_toasts_list(group: char_p::Ref<'_>, tag: extern "C" fn(char_p::Raw)) -> bool {
    let Some(tags) = toasts(|toasts| toasts.tags(group.to_str())) else { return false };
    for shown in tags {
        if let Ok(shown) = char_p::Box::try_from(shown) {
            tag(shown.as_ref().into());
        }
    }
    true
}

#[ffi_export]
pub fn loom_toasts_remove(tag: char_p::Ref<'_>, group: char_p::Ref<'_>) {
    toasts(|toasts| toasts.remove(tag.to_str(), group.to_str()));
}

#[ffi_export]
pub fn loom_toasts_clear() {
    toasts(|toasts| toasts.clear());
}

#[cfg(test)]
mod tests {
    use super::*;

    extern "C" fn ignore(_: char_p::Raw, _: char_p::Raw) {}

    #[test]
    fn connecting_names_the_app_for_the_user_and_bad_xml_is_refused() {
        let app = "org.telegram.loom.tests";
        let toasts = Toasts::connect(app, "Loom tests", "text", ignore).unwrap();
        assert_eq!(CURRENT_USER.open(key(app)).unwrap().get_string("DisplayName").unwrap(), "Loom tests");
        assert!(toasts.show("<toast><visual>", "1", "tests").is_err());
        assert!(toasts.show("<toast/>", &"1".repeat(65), "tests").is_err());
        CURRENT_USER.remove_tree(key(app)).unwrap();
    }
}
