## The built-in OpenUI component name -> renderer table. Each reconciler copies it, so
## `reconciler.register(name, component)` customises one surface without global state.
class_name OUIComponentRegistry
extends RefCounted


static func defaults() -> Dictionary:
	var switches := OUIFormComponents.ToggleGroup.new()
	switches.use_switch = true
	switches.component_type = "switch"
	return {
		# layout
		"Stack": OUILayoutComponents.Stack.new(),
		"Card": OUILayoutComponents.Card.new(),
		"Separator": OUILayoutComponents.SeparatorLine.new(),
		"Tabs": OUILayoutComponents.Tabs.new(),
		"TabItem": OUILayoutComponents.TabItem.new(),
		"Accordion": OUILayoutComponents.Accordion.new(),
		"AccordionItem": OUILayoutComponents.AccordionItem.new(),
		"Steps": OUIExtraComponents.Steps.new(),
		"StepsItem": OUIExtraComponents.StepsItem.new(),
		"Carousel": OUIExtraComponents.Carousel.new(),
		"Modal": OUIExtraComponents.Modal.new(),
		# content
		"TextContent": OUIContentComponents.TextContent.new(),
		"Label": OUIContentComponents.FieldLabel.new(),
		"CardHeader": OUIContentComponents.CardHeader.new(),
		"Callout": OUIContentComponents.Callout.new(),
		"Image": OUIContentComponents.ImageView.new(),
		"Tag": OUIContentComponents.Tag.new(),
		"TagBlock": OUIContentComponents.TagBlock.new(),
		"Metric": OUIContentComponents.Metric.new(),
		"ProgressBar": OUIContentComponents.ProgressBarView.new(),
		"Table": OUITableComponents.Table.new(),
		"Icon": OUIExtraComponents.IconView.new(),
		"ImageGallery": OUIExtraComponents.ImageGallery.new(),
		"CodeBlock": OUIExtraComponents.CodeBlock.new(),
		"MarkDownRenderer": OUIExtraComponents.MarkDownRenderer.new(),
		# charts
		"BarChart": OUIChartView.BarChart.new(),
		"LineChart": OUIChartView.LineChart.new(),
		"AreaChart": OUIChartView.AreaChart.new(),
		"HorizontalBarChart": OUIChartView.HorizontalBarChart.new(),
		"RadarChart": OUIChartView.RadarChart.new(),
		"PieChart": OUIChartView.PieChart.new(),
		# forms
		"Form": OUIFormComponents.Form.new(),
		"FormControl": OUIFormComponents.FormControl.new(),
		"Input": OUIFormComponents.InputField.new(),
		"TextArea": OUIFormComponents.TextAreaField.new(),
		"Select": OUIFormComponents.SelectField.new(),
		"Slider": OUIFormComponents.SliderField.new(),
		"CheckBoxGroup": OUIFormComponents.ToggleGroup.new(),
		"SwitchGroup": switches,
		"RadioGroup": OUIFormComponents.RadioGroupField.new(),
		"DatePicker": OUIExtraComponents.DatePicker.new(),
		# buttons
		"Button": OUIButtonComponents.ButtonView.new(),
		"Buttons": OUIButtonComponents.ButtonRow.new(),
		"IconButton": OUIExtraComponents.IconButton.new(),
	}
