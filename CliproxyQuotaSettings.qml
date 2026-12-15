import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "translations.js" as Tr

PluginSettings {
    id: root
    pluginId: "cliproxyQuota"

    property string lang: (SessionData.locale || Qt.locale().name).split(/[_-]/)[0]
    function tr(key) {
        return Tr.tr(key, lang);
    }

    readonly property string defaultVaultCommand: "secret-tool lookup Title \"cliproxyapi api key\""

    property string editingVariantId: ""
    property int formRefreshInterval: 2
    property bool formShowInstanceLabel: false
    property bool formShowAllGroups: false

    function resetInstanceForm() {
        editingVariantId = "";
        instanceNameField.text = "";
        instanceEndpointField.text = "";
        instanceVaultField.text = "";
        instanceKeyField.text = "";
        instanceKeyField.passwordVisible = false;
        instanceUntrackedField.text = "";
        instancePinnedQuotasField.text = "";
        formRefreshInterval = 2;
        instanceRefreshSlider.value = formRefreshInterval;
        formShowInstanceLabel = false;
        formShowAllGroups = false;
    }

    function loadInstanceForEdit(variant) {
        if (!variant)
            return;
        editingVariantId = String(variant.id || "");
        instanceNameField.text = String(variant.name || "");
        instanceEndpointField.text = String(variant.endpointOverride || "");
        instanceVaultField.text = String(variant.vaultCommand ?? "");
        instanceKeyField.text = String(variant.literalKey || "");
        instanceKeyField.passwordVisible = false;
        instanceUntrackedField.text = String(variant.untrackedProviders || "");
        instancePinnedQuotasField.text = String(variant.pinnedQuotas || "");
        formRefreshInterval = Number(variant.refreshInterval) || 2;
        instanceRefreshSlider.value = formRefreshInterval;
        formShowInstanceLabel = Boolean(variant.showInstanceLabel);
        formShowAllGroups = Boolean(variant.showAllGroups);
    }

    function saveInstanceForm() {
        var name = instanceNameField.text.trim();
        if (name === "") {
            ToastService.showError(root.tr("Please enter an instance name"));
            return;
        }
        var config = {
            endpointOverride: instanceEndpointField.text.trim(),
            vaultCommand: instanceVaultField.text,
            literalKey: instanceKeyField.text,
            untrackedProviders: instanceUntrackedField.text,
            pinnedQuotas: instancePinnedQuotasField.text,
            refreshInterval: formRefreshInterval,
            showInstanceLabel: formShowInstanceLabel,
            showAllGroups: formShowAllGroups
        };
        if (editingVariantId !== "") {
            config.name = name;
            updateVariant(editingVariantId, config);
            ToastService.showInfo(root.tr("Instance updated: %1").replace("%1", name));
        } else {
            createVariant(name, config);
            ToastService.showInfo(root.tr("Instance created: %1").replace("%1", name));
        }
        resetInstanceForm();
    }

    StyledText {
        width: parent.width
        text: "CLIProxyAPI Quota Settings"
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        text: "The API key is looked up at every fetch, first source that answers wins: the vault command, then pi's CLIProxyAPI config, then the literal key below. Nothing here is required on a machine where pi is already configured."
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    StringSetting {
        settingKey: "vaultCommand"
        label: "Vault Lookup Command"
        description: "Shell command printing the API key, e.g. a secret-tool lookup against KeePassXC or GNOME Keyring. Clear the field to skip the vault entirely."
        defaultValue: "secret-tool lookup Title \"cliproxyapi api key\""
        placeholder: "secret-tool lookup Title \"cliproxyapi api key\""
    }

    StringSetting {
        settingKey: "endpointOverride"
        label: "Endpoint URL"
        description: "CLIProxyAPI server URL. Any path is stripped to the origin, so pasting an /v1 base works. Leave empty to use pi's configured endpoint."
        defaultValue: ""
        placeholder: "https://your-proxy.example.com"
    }

    StringSetting {
        settingKey: "literalKey"
        label: "API Key (literal)"
        description: "Last resort when neither the vault nor pi's config holds the key. Stored in plain text in the DMS plugin settings — prefer the vault command."
        defaultValue: ""
        placeholder: ""
    }

    StringSetting {
        settingKey: "untrackedProviders"
        label: "Untracked Providers"
        description: "Comma-separated provider names whose problems stay off the taskbar warning. Toggled from the popout's bell button too. Every provider always stays visible in the popout."
        defaultValue: ""
        placeholder: "provider-one, provider-two"
    }

    SliderSetting {
        settingKey: "refreshInterval"
        label: "Refresh Interval"
        description: "How often quota is fetched. The server caches for two minutes, so polling faster only re-reads its cache."
        defaultValue: 2
        minimum: 1
        maximum: 30
        unit: "min"
        startIcon: "schedule"
    }

    StringSetting {
        settingKey: "pinnedQuotas"
        label: root.tr("Pinned Quotas")
        description: root.tr("Comma-separated specs to pin in the taskbar pill: provider, provider/group, or provider/account/group. Use * for all providers, or leave empty to follow the focused provider. Also toggled from the popout.")
        defaultValue: ""
        placeholder: "* or provider-one, provider-two/group-id"
    }

    ToggleSetting {
        settingKey: "showAllGroups"
        label: root.tr("Show all quota groups in bar")
        description: root.tr("Show a ring and percentage for each quota group of each provider in the taskbar pill instead of only the lowest group.")
        defaultValue: false
    }

    Rectangle {
        width: parent.width
        height: 1
        color: Theme.outline
        opacity: 0.3
    }

    StyledText {
        width: parent.width
        text: root.tr("Instances")
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        text: root.tr("Configure additional CLIProxyAPI servers as separate taskbar widgets. Once any named instance is added, DMS's Bar Settings → Add Widget lists only the named instances (CLIProxyAPI Quota - <name>); existing default widgets keep working, and deleting all named instances restores the bare widget entry.")
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    StyledRect {
        width: parent.width
        height: instancesListColumn.implicitHeight + Theme.spacingM * 2
        radius: Theme.cornerRadius
        color: Theme.chipSurface

        Column {
            id: instancesListColumn
            anchors.fill: parent
            anchors.margins: Theme.spacingM
            spacing: Theme.spacingS

            StyledText {
                visible: root.variants.length === 0
                width: parent.width
                text: root.tr("No instances configured yet")
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
            }

            Repeater {
                model: root.variants.length

                delegate: StyledRect {
                    id: instanceItem
                    required property int index
                    readonly property var item: root.variants[index] || ({})
                    readonly property bool editing: root.editingVariantId !== "" && root.editingVariantId === String(item.id || "")

                    width: instancesListColumn.width
                    height: instanceRow.implicitHeight + Theme.spacingS * 2
                    radius: Theme.cornerRadius
                    color: editing ? Theme.withAlpha(Theme.primary, 0.12) : Theme.chipSurfaceNested
                    border.width: editing ? 1 : 0
                    border.color: Theme.primary

                    Row {
                        id: instanceRow
                        anchors.fill: parent
                        anchors.margins: Theme.spacingS
                        spacing: Theme.spacingS

                        Column {
                            width: parent.width - instanceActions.width - Theme.spacingS
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            StyledText {
                                width: parent.width
                                text: instanceItem.item.name || ""
                                elide: Text.ElideRight
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }

                            StyledText {
                                width: parent.width
                                text: (instanceItem.item.endpointOverride || root.tr("No endpoint"))
                                    + " · " + (Number(instanceItem.item.refreshInterval) || 2) + " min"
                                elide: Text.ElideRight
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }
                        }

                        Row {
                            id: instanceActions
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.spacingXS

                            DActionButton {
                                iconName: "edit"
                                buttonSize: 32
                                tooltipText: root.tr("Edit")
                                iconColor: Theme.surfaceText
                                onClicked: root.loadInstanceForEdit(instanceItem.item)
                            }

                            DActionButton {
                                iconName: "delete"
                                buttonSize: 32
                                tooltipText: root.tr("Delete")
                                iconColor: Theme.error
                                onClicked: {
                                    var removedId = String(instanceItem.item.id || "");
                                    var removedName = String(instanceItem.item.name || "");
                                    if (root.editingVariantId === removedId)
                                        root.resetInstanceForm();
                                    root.removeVariant(removedId);
                                    ToastService.showInfo(root.tr("Instance removed: %1").replace("%1", removedName));
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    StyledRect {
        width: parent.width
        height: instanceFormColumn.implicitHeight + Theme.spacingL * 2
        radius: Theme.cornerRadius
        color: Theme.chipSurface

        Column {
            id: instanceFormColumn
            anchors.fill: parent
            anchors.margins: Theme.spacingL
            spacing: Theme.spacingM

            StyledText {
                width: parent.width
                text: root.editingVariantId !== "" ? root.tr("Edit Instance") : root.tr("Add Instance")
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Font.Medium
                color: Theme.surfaceText
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS

                StyledText {
                    text: root.tr("Instance Name")
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }

                DTextField {
                    id: instanceNameField
                    width: parent.width
                    placeholderText: root.tr("Work")
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS

                StyledText {
                    text: root.tr("Endpoint URL")
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }

                DTextField {
                    id: instanceEndpointField
                    width: parent.width
                    placeholderText: "https://your-proxy.example.com"
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS

                StyledText {
                    text: root.tr("Vault Lookup Command")
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }

                StyledText {
                    width: parent.width
                    text: root.tr("Leave empty to skip the vault for this instance, or enter a lookup command for this server's key.")
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                }

                DTextField {
                    id: instanceVaultField
                    width: parent.width
                    text: ""
                    placeholderText: root.defaultVaultCommand
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS

                StyledText {
                    text: root.tr("API Key (literal)")
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }

                DTextField {
                    id: instanceKeyField
                    width: parent.width
                    echoMode: TextInput.Password
                    showPasswordToggle: true
                    placeholderText: ""
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS

                StyledText {
                    text: root.tr("Untracked Providers")
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }

                DTextField {
                    id: instanceUntrackedField
                    width: parent.width
                    placeholderText: "provider-one, provider-two"
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS

                StyledText {
                    text: root.tr("Pinned Quotas")
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }

                StyledText {
                    width: parent.width
                    text: root.tr("Comma-separated specs to pin in the taskbar pill: provider, provider/group, or provider/account/group. Use * for all providers, or leave empty to follow the focused provider. Also toggled from the popout.")
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                }

                DTextField {
                    id: instancePinnedQuotasField
                    width: parent.width
                    placeholderText: "* or provider-one, provider-two/group-id"
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingXS

                StyledText {
                    text: root.tr("Refresh Interval")
                    font.pixelSize: Theme.fontSizeSmall
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }

                DSlider {
                    id: instanceRefreshSlider
                    width: parent.width
                    upDownKeysStep: false
                    wheelEnabled: false
                    value: root.formRefreshInterval
                    minimum: 1
                    maximum: 30
                    unit: "min"
                    startIcon: "schedule"
                    onSliderValueChanged: newValue => {
                        root.formRefreshInterval = newValue;
                    }
                }
            }

            DToggle {
                width: parent.width
                text: root.tr("Show instance label in bar")
                description: root.tr("Display this instance's name beside its quota in the taskbar pill.")
                checked: root.formShowInstanceLabel
                onToggled: isChecked => {
                    root.formShowInstanceLabel = isChecked;
                }
            }

            DToggle {
                width: parent.width
                text: root.tr("Show all quota groups in bar")
                description: root.tr("Show a ring and percentage for each quota group of each provider in the taskbar pill instead of only the lowest group.")
                checked: root.formShowAllGroups
                onToggled: isChecked => {
                    root.formShowAllGroups = isChecked;
                }
            }

            Row {
                spacing: Theme.spacingS

                DButton {
                    text: root.editingVariantId !== "" ? root.tr("Save Changes") : root.tr("Add Instance")
                    iconName: root.editingVariantId !== "" ? "check" : "add"
                    onClicked: root.saveInstanceForm()
                }

                DButton {
                    visible: root.editingVariantId !== ""
                    variant: "outlined"
                    text: root.tr("Cancel")
                    onClicked: root.resetInstanceForm()
                }
            }
        }
    }
}
