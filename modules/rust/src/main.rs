use std::io::{self, Read};
use serde_json::{json, Value};
fn execute(request: &Value) -> Result<Value, &'static str> {
    if request["version"] != 1 { return Err("Unsupported protocol"); }
    let values = request["input"]["values"].as_array().ok_or("Missing values")?;
    if values.is_empty() || values.len() > 1000 { return Err("Invalid count"); }
    let numbers: Vec<f64> = values.iter().map(|v| v.as_f64().filter(|n| n.is_finite() && n.abs() <= 1e100).ok_or("Invalid number")).collect::<Result<_, _>>()?;
    Ok(json!({"version": 1, "output": {"mean": numbers.iter().map(|n| n / numbers.len() as f64).sum::<f64>(), "count": numbers.len()}}))
}
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut input = String::new();
    io::stdin().take(65537).read_to_string(&mut input)?;
    if input.len() > 65536 { return Err("Input too large".into()); }
    println!("{}", execute(&serde_json::from_str(&input)?)?);
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn computes_mean() { assert_eq!(execute(&json!({"version":1,"input":{"values":[2,4,6]}})).unwrap()["output"]["mean"], 4.0); }
    #[test] fn rejects_empty() { assert!(execute(&json!({"version":1,"input":{"values":[]}})).is_err()); }
    #[test] fn rejects_text() { assert!(execute(&json!({"version":1,"input":{"values":["2"]}})).is_err()); }
}
